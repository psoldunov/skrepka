extension DaemonProxy {
    /// The daemon's settings and the history figures that go with them.
    public func settings() async throws -> SettingsDocument {
        try await invoke(SkrepkaInterface.Member.settings, ())
    }

    /// Changes the settings `patch` names and leaves the rest alone. An
    /// `ok: false` answer says in a sentence what was refused.
    public func setSettings(_ patch: SettingsPatch) async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.setSettings, patch)
    }
}
