import SkrepkaRules
import SkrepkaSync

/// What `--port` means for the two listeners.
///
/// Fixed by default rather than whatever the kernel hands out, because a port
/// that changes on every start is one no firewall rule can name: NixOS ships
/// its firewall on and dropping, and a Mac dialling a NixOS machine on a random
/// port only ever saw "Could not connect".
///
/// ``SkrepkaPorts`` — 27182 and 27183 — are unassigned in the IANA registry and
/// sit below Linux's ephemeral range (32768–60999), so no outgoing connection
/// is ever holding one when the daemon starts. The NixOS module's
/// `openFirewall` opens exactly that pair.
extension ListenerPorts {
    /// Only Skrepka's own pair may be traded for a free one: refusing to start
    /// because another program sat on 27182 would take capture down with sync.
    ///
    /// - Parameter configured: the port `--port` named, or nil for Skrepka's own.
    init(configured: Int?) {
        self.init(sync: configured ?? SkrepkaPorts.sync, mayFallBack: configured == nil)
    }
}
