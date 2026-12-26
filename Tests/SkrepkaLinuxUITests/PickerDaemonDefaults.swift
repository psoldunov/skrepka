import SkrepkaIPC

@testable import SkrepkaLinuxUI

/// The actions and previews no paging or retry test looks at.
extension PickerDaemon {
    /// Succeeds.
    ///
    /// - Parameters:
    ///   - selector: The entry; ignored.
    ///   - style: The style; ignored.
    /// - Returns: Success.
    func copy(_ selector: ClipSelector, style: CopyStyle) async throws -> ActionDocument {
        .succeeded()
    }

    /// Succeeds.
    ///
    /// - Parameters:
    ///   - selector: The entry; ignored.
    ///   - pinned: The state; ignored.
    /// - Returns: Success.
    func setPinned(_ selector: ClipSelector, _ pinned: Bool) async throws -> ActionDocument {
        .succeeded()
    }

    /// Succeeds.
    ///
    /// - Parameter selector: The entry; ignored.
    /// - Returns: Success.
    func delete(_ selector: ClipSelector) async throws -> ActionDocument {
        .succeeded()
    }

    /// Never has a picture.
    ///
    /// - Parameters:
    ///   - selector: The entry; ignored.
    ///   - maxBytes: The limit; ignored.
    /// - Returns: Nothing.
    /// - Throws: Always.
    func preview(_ selector: ClipSelector, maxBytes: UInt32) async throws -> PreviewDocument {
        throw IPCError.noReply(member: SkrepkaInterface.Member.preview.name)
    }
}
