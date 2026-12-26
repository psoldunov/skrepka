import SkrepkaRules
import Testing

@Suite("Setting limits")
struct SettingLimitTests {
    private static let megabyte = 1024 * 1024

    @Test(
        "a menu offers these, and starts on the default",
        arguments: [
            (
                .items, ["100 items", "250 items", "500 items", "1000 items", "5000 items", "Unlimited"],
                "500 items"
            ),
            (.ageDays, ["1 day", "7 days", "30 days", "90 days", "1 year", "Never"], "30 days"),
            (.fileBytes, ["Off", "1 MB", "5 MB", "10 MB", "20 MB", "32 MB"], "32 MB"),
        ] as [(SettingLimit, [String], String)])
    func offered(limit: SettingLimit, labels: [String], start: String) {
        #expect(limit.choices(including: limit.defaultValue).map(limit.label(for:)) == labels)
        #expect(limit.choices(including: 0).map(limit.label(for:)) == labels)
        #expect(limit.label(for: limit.defaultValue) == start)
    }

    @Test("a value that is not offered joins the menu where it belongs, under its own name")
    func foreignValue() {
        #expect(SettingLimit.items.choices(including: 300) == [100, 250, 300, 500, 1000, 5000, 0])
        let odd = Self.megabyte * 25 / 2
        #expect(SettingLimit.fileBytes.choices(including: odd)[4] == odd)
        #expect(SettingLimit.fileBytes.label(for: odd) == "12.5 MB")
    }

    @Test("a limit of one is named in the singular")
    func limitOfOne() {
        #expect(SettingLimit.items.label(for: 1) == "1 item")
        #expect(SettingLimit.ageDays.label(for: 1) == "1 day")
    }

    @Test(
        "zero and the maximum are accepted; past either end is refused, naming the setting",
        arguments: [(.items, "item limit"), (.ageDays, "age limit"), (.fileBytes, "file size limit")]
            as [(SettingLimit, String)])
    func bounds(limit: SettingLimit, name: String) {
        #expect(limit.refusal(of: 0) == nil)
        #expect(limit.refusal(of: limit.maximum) == nil)
        #expect(limit.refusal(of: -1)?.contains(name) == true)
        #expect(limit.refusal(of: limit.maximum + 1)?.contains(name) == true)
    }
}
