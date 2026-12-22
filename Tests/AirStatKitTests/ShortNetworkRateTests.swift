import Testing
import Foundation
@testable import AirStatKit
@testable import AirStatUI

@Suite("Short network rates in the menu bar")
struct ShortNetworkRateTests {

    private func text(_ bytes: Double, _ unit: NetworkRateUnit = .bytes,
                      _ style: ByteUnitStyle = .decimal) -> String {
        MetricFormatter(byteStyle: style, networkUnit: unit, shortensNetworkRates: true)
            .menuBarNetworkRate(bytes, compact: true)
            .replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
    }

    @Test("one letter, at most three digits")
    func shortForm() {
        #expect(text(0) == "0K")
        #expect(text(100) == "0.1K")
        #expect(text(111_000) == "111K")
        #expect(text(1_200_000) == "1.2M")
        #expect(text(13_875, .bits) == "111K")
        #expect(text(9_970) == "10K")
        #expect(text(999_700) == "1.0M")
        #expect(text(1010 * 1024, .bytes, .binary) == "1.0M")
        #expect(text(.nan) == MetricFormatter.unavailable)
    }

    @Test("no rate is longer than the width reserved for it")
    func neverOverrunsReservation() {
        for unit in NetworkRateUnit.allCases {
            for style in ByteUnitStyle.allCases {
                for step in stride(from: 0.0, through: 10.9, by: 0.01) {
                    #expect(text(pow(10, step), unit, style).count <= 4)
                }
            }
        }
    }

    @Test("off by default, and off leaves the menu bar text as it was")
    func offByDefault() throws {
        #expect(!GeneralSettings().shortensNetworkRates)
        #expect(try !JSONDecoder().decode(GeneralSettings.self, from: Data("{}".utf8)).shortensNetworkRates)
        let formatter = MetricFormatter()
        #expect(formatter.menuBarNetworkRate(111_000, compact: true) == "111KB")
        #expect(formatter.menuBarNetworkRate(111_000) == "111 KB/s")
    }

    @Test("the choice survives being saved and loaded")
    func roundTrips() throws {
        let saved = try JSONEncoder().encode(GeneralSettings(shortensNetworkRates: true))
        #expect(try JSONDecoder().decode(GeneralSettings.self, from: saved).shortensNetworkRates)
    }

    @Test("the paired readout reserves the shorter width")
    func reservesLess() throws {
        var settings = Settings()
        settings.menuBar.items = [MenuBarItemConfig(metric: .networkThroughput,
                                                    style: MenuBarMetric.networkThroughput.supportedStyles[0])]
        settings.general.shortensNetworkRates = true
        let model = MenuBarRenderModel(snapshot: SnapshotFixtures.nominal,
                                       history: MetricHistory(capacity: 60, sampleInterval: 1),
                                       settings: settings, isStale: false)
        let item = try #require(model.items.first)
        #expect(item.primary.widestText == "999M")
        #expect(item.secondary?.widestText == "999M")
        #expect(item.accessibilityLabel.contains("/s"))
    }
}
