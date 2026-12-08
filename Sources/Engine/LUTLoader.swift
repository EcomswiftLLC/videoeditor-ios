import Foundation

/// A parsed 3D LUT, ready for CIColorCubeWithColorSpace (RGBA float, red fastest).
struct LUTCube: Equatable {
    var title: String
    var dimension: Int
    var domainMin: [Double]
    var domainMax: [Double]
    var data: Data
}

/// Reads Adobe/Resolve `.cube` 3D LUT files: TITLE, LUT_3D_SIZE, DOMAIN_MIN, DOMAIN_MAX, # comments, then
/// size³ lines of "r g b" with red changing fastest. 1D LUTs are rejected with a clear message.
enum LUTLoader {
    static let maxDimension = 65

    static func load(_ url: URL) throws -> LUTCube {
        guard let data = try? Data(contentsOf: url) else { throw MTEngineError.lutInvalid("the file could not be read.") }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw MTEngineError.lutInvalid("it is not a text file.")
        }
        return try parse(text)
    }

    static func parse(_ text: String) throws -> LUTCube {
        var title = ""
        var size = 0
        var domainMin = [0.0, 0.0, 0.0]
        var domainMax = [1.0, 1.0, 1.0]
        var values: [Float] = []
        var expected = 0
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let upper = line.uppercased()
            if upper.hasPrefix("TITLE") {
                title = line.dropFirst(5).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                continue
            }
            if upper.hasPrefix("LUT_1D_SIZE") {
                throw MTEngineError.lutInvalid("it is a 1D LUT. Montara uses 3D LUTs (LUT_3D_SIZE).")
            }
            if upper.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                guard parts.count >= 2, let n = Int(parts[1]) else { throw MTEngineError.lutInvalid("the LUT_3D_SIZE line is not readable.") }
                guard n >= 2, n <= maxDimension else { throw MTEngineError.lutInvalid("its size \(n) is outside 2…\(maxDimension).") }
                size = n
                expected = n * n * n
                values.reserveCapacity(expected * 4)
                continue
            }
            if upper.hasPrefix("DOMAIN_MIN") || upper.hasPrefix("DOMAIN_MAX") {
                let nums = line.split(separator: " ", omittingEmptySubsequences: true).dropFirst().compactMap { Double($0) }
                guard nums.count == 3 else { throw MTEngineError.lutInvalid("a DOMAIN line needs three numbers.") }
                if upper.hasPrefix("DOMAIN_MIN") { domainMin = nums } else { domainMax = nums }
                continue
            }
            if let first = upper.first, first.isLetter {
                // Other keywords (LUT_IN_VIDEO_RANGE and similar) are ignored.
                continue
            }
            let nums = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).compactMap { Float($0) }
            guard nums.count == 3 else { throw MTEngineError.lutInvalid("a color line does not have three numbers.") }
            guard size > 0 else { throw MTEngineError.lutInvalid("color values come before LUT_3D_SIZE.") }
            values.append(nums[0]); values.append(nums[1]); values.append(nums[2]); values.append(1)
        }
        guard size > 0 else { throw MTEngineError.lutInvalid("it has no LUT_3D_SIZE line.") }
        guard values.count / 4 == expected else {
            throw MTEngineError.lutInvalid("it has \(values.count / 4) color values but \(expected) were expected.")
        }
        guard zip(domainMax, domainMin).allSatisfy({ $0 > $1 }) else { throw MTEngineError.lutInvalid("DOMAIN_MAX must be larger than DOMAIN_MIN.") }
        // DOMAIN_MIN/MAX describe the INPUT range; output values are used as written. The renderer maps input colours
        // into the domain before the lookup (FrameRenderer.applyColor), so the domain is applied exactly once.
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        return LUTCube(title: title, dimension: size, domainMin: domainMin, domainMax: domainMax, data: data)
    }

#if DEBUG
    /// `load` off the main thread.
    static func loadAsync(_ url: URL) async throws -> LUTCube {
        try await Task.detached(priority: .userInitiated) { try load(url) }.value
    }
#endif

    /// `importLUT` off the main thread (parsing a 65³ cube takes a moment). Prefer this from the UI.
    static func importLUTAsync(from url: URL, into projectID: UUID, store: ProjectStore) async throws -> LUTAsset {
        try await Task.detached(priority: .userInitiated) { try importLUT(from: url, into: projectID, store: store) }.value
    }

    /// Validates a .cube file and copies it into the project's luts/ folder. Add the result to `project.luts`.
    static func importLUT(from url: URL, into projectID: UUID, store: ProjectStore) throws -> LUTAsset {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let cube = try load(url)
        try store.prepare(projectID)
        let fileName = "\(UUID().uuidString).cube"
        let dest = store.lutFolder(projectID).appendingPathComponent(fileName)
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            ProjectStore.touch(dest)
        } catch {
            throw MTEngineError.copyFailed(url.lastPathComponent)
        }
        let name = cube.title.isEmpty ? url.deletingPathExtension().lastPathComponent : cube.title
        return LUTAsset(fileName: fileName, displayName: name, dimension: cube.dimension)
    }
}
