import Foundation
import Testing

/// One case of `scripts/benchmarks/run-samples.json`, shared with Android and the scripts.
struct RunSample: CustomTestStringConvertible, Sendable {
    let name: String
    let document: Data
    /// The key path iOS rejects the document with, nil when it must decode.
    let iosError: String?

    var testDescription: String { name }

    static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("../../../scripts/benchmarks/run-samples.json")
        .standardized

    static func load() throws -> [RunSample] {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        let cases = json as? [[String: Any]] ?? []
        return try cases.map { sample in
            RunSample(
                name: sample["name"] as? String ?? "",
                document: try JSONSerialization.data(
                    withJSONObject: sample["run"] ?? NSNull(), options: [.fragmentsAllowed]),
                iosError: sample["ios_error"] as? String ?? sample["error"] as? String
            )
        }
    }
}

private func decode(_ json: String) throws -> RunFile {
    try RunFile(json: Data(json.utf8))
}

private func error(of decode: () throws -> RunFile) -> RunFileError? {
    do {
        _ = try decode()
        return nil
    } catch let error as RunFileError {
        return error
    } catch {
        Issue.record("not a RunFileError: \(error)")
        return nil
    }
}

private func error(decoding json: String) -> RunFileError? {
    error { try decode(json) }
}

private func runArguments(_ json: String) -> [String] {
    ["/var/containers/Bundle/Application/SplatKitDev.app/SplatKitDev", RunFile.argument, json]
}

@Suite struct RunFileSamplesTests {
    @Test func samplesExist() throws {
        #expect(try RunSample.load().count > 10)
    }

    @Test(arguments: try RunSample.load())
    func sample(_ sample: RunSample) throws {
        if let expected = sample.iosError {
            let failure = error { try RunFile(json: sample.document) }
            #expect(failure?.keyPath == expected,
                    "\(failure.map(String.init(describing:)) ?? "decoded")")
        } else {
            #expect(throws: Never.self) { try RunFile(json: sample.document) }
        }
    }
}

@Suite struct RunFileDecodingTests {
    @Test func decodesEveryField() throws {
        let run = try decode("""
            {"schema_version": 1,
             "world": {"file": "house.spz", "source_frame": "RDF", "collider": "house.glb"},
             "renderer": {"quality": "ultra", "budget": 0, "subpixel": 0.5,
                          "lod_error_pixels": 0.5, "lod_splat_limit": 1000000},
             "pose": [0, 1.2, 3, -1.57, 0.1],
             "run": {"seconds": 12.5, "orbit": {"anchor": [0, 1, 0], "degrees": -120},
                     "capture_at": 4, "monitor": true}}
            """)
        let world = RunFile.World(file: "house.spz", sourceFrame: "RDF", collider: "house.glb")
        #expect(run.world == world)
        #expect(run.world?.streamsTiles == false)
        let renderer = RunFile.Renderer(quality: .ultra, budget: 0, subpixel: 0.5,
                                        lodErrorPixels: 0.5, lodSplatLimit: 1_000_000)
        #expect(run.renderer == renderer)
        #expect(run.pose == RunFile.Pose(x: 0, y: 1.2, z: 3, yaw: -1.57, pitch: 0.1))
        let orbit = RunFile.Orbit(anchor: SIMD3(0, 1, 0), degrees: -120)
        #expect(run.run == RunFile.Run(seconds: 12.5, orbit: orbit, captureAt: 4, monitor: true))
    }

    @Test func aJsonWorldStreamsTiles() throws {
        let run = try decode(#"{"schema_version": 1, "world": {"file": "city/tileset.JSON"}}"#)
        #expect(run.world?.streamsTiles == true)
    }

    @Test func errorsNameTheKeyAndTheProblem() {
        let misspelt = error(
            decoding: #"{"schema_version": 1, "renderer": {"lod_eror_pixels": 0.5}}"#)
        #expect(misspelt?.description == "renderer.lod_eror_pixels: unknown key")
        let text = error(decoding: #"{"schema_version": 1, "renderer": {"subpixel": "1.o"}}"#)
        #expect(text?.description == "renderer.subpixel: expected a number")
        let missing = error(
            decoding: #"{"schema_version": 1, "run": {"orbit": {"degrees": 90}, "seconds": 3}}"#)
        #expect(missing?.description == "run.orbit.anchor: required")
    }

    @Test func rejectsANumberForABoolean() {
        let failure = error(
            decoding: #"{"schema_version": 1, "run": {"seconds": 3, "monitor": 1}}"#)
        #expect(failure?.keyPath == "run.monitor")
    }

    @Test func rejectsABooleanForANumber() {
        let failure = error(decoding: #"{"schema_version": 1, "renderer": {"subpixel": true}}"#)
        #expect(failure?.keyPath == "renderer.subpixel")
    }

    @Test func rejectsNullForAValue() {
        let failure = error(decoding: #"{"schema_version": 1, "renderer": {"budget": null}}"#)
        #expect(failure?.keyPath == "renderer.budget")
    }

    @Test func rejectsAnEmptyWorldFile() {
        let failure = error(decoding: #"{"schema_version": 1, "world": {"file": ""}}"#)
        #expect(failure?.keyPath == "world.file")
    }

    @Test func rejectsASectionThatIsNotAnObject() {
        let failure = error(decoding: #"{"schema_version": 1, "run": 30}"#)
        #expect(failure?.keyPath == "run")
    }

    @Test func rejectsADocumentThatIsNotAnObject() {
        #expect(error(decoding: "[1]") != nil)
        #expect(error(decoding: "{") != nil)
    }

    @Test func rejectsANegativeCaptureTime() {
        let failure = error(
            decoding: #"{"schema_version": 1, "run": {"seconds": 3, "capture_at": -1}}"#)
        #expect(failure?.keyPath == "run.capture_at")
    }

    @Test func rejectsASplatLimitPastThirtyTwoBits() {
        let failure = error(
            decoding: #"{"schema_version": 1, "renderer": {"lod_splat_limit": 4294967296}}"#)
        #expect(failure?.keyPath == "renderer.lod_splat_limit")
    }

    @Test func encodesTheAcceptedDocumentCompactly() throws {
        let run = try decode(
            #"{"schema_version": 1, "renderer": {"quality": "fast"}, "run": {"seconds": 2}}"#)
        let compact = #"{"renderer":{"quality":"fast"},"run":{"seconds":2},"schema_version":1}"#
        #expect(run.compactJSON == compact)
        #expect(try decode(run.compactJSON) == run)
    }
}

@Suite struct RunFileArgumentTests {
    @Test func noRunArgumentIsInteractive() throws {
        let run = try RunFile(arguments: ["/path/SplatKitDev"])
        #expect(run == RunFile())
        #expect(run.run == nil)
    }

    @Test func systemArgumentsAreIgnored() throws {
        let run = try RunFile(
            arguments: ["/path/SplatKitDev", "-NSDocumentRevisionsDebugMode", "YES"])
        #expect(run == RunFile())
    }

    @Test func runArgumentCarriesTheDocument() throws {
        let arguments = runArguments(#"{"schema_version": 1, "run": {"seconds": 30}}"#)
        let run = try RunFile(arguments: arguments)
        #expect(run.run?.seconds == 30)
    }

    @Test func anOldFlagNamesItself() {
        let failure = error {
            try RunFile(arguments: ["/path/SplatKitDev", "--world", "scene.lodsplat"])
        }
        #expect(failure == .unknownArgument("--world"))
        #expect(failure?.description == "unknown argument --world; pass settings in --run")
    }

    @Test func anOldFlagNextToARunFails() {
        let arguments = runArguments(#"{"schema_version": 1}"#) + ["--hud", "0"]
        let failure = error { try RunFile(arguments: arguments) }
        #expect(failure == .unknownArgument("--hud"))
    }

    @Test func runWithoutAValueFails() {
        let failure = error { try RunFile(arguments: ["/path/SplatKitDev", RunFile.argument]) }
        #expect(failure == .missingDocument)
    }

    @Test func runTwiceFails() {
        let json = #"{"schema_version": 1}"#
        let arguments = runArguments(json) + [RunFile.argument, json]
        #expect(error { try RunFile(arguments: arguments) } == .repeatedArgument)
    }

    @Test func anInvalidRunDocumentFails() {
        let arguments = runArguments(#"{"schema_version": 1, "hud": false}"#)
        let failure = error { try RunFile(arguments: arguments) }
        #expect(failure?.keyPath == "hud")
    }
}
