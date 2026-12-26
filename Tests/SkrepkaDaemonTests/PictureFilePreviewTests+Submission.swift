import Foundation
import SkrepkaIPC
import Testing

@testable import SkrepkaDaemon

extension PictureFilePreviewTests {
    /// Verifies queue acceptance does not claim a clip identity before file processing finishes.
    @Test("a file submission accepts the copy without naming a stored clip")
    func acceptedFileHasNoSubject() async throws {
        let (daemon, directory) = try ForeignFileWriteTests.daemon()
        let file = directory.appending(path: "queued.png")
        try Self.png.write(to: file)
        let answer = await daemon.submit(
            SubmitRequest(representations: [
                "text/uri-list": Data(file.absoluteString.utf8).base64EncodedString()
            ]))

        #expect(answer.ok)
        #expect(answer.detail == "accepted")
        #expect(answer.subject == nil)
    }
}
