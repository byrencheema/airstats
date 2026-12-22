import Foundation
import WidgetKit

/// Asks WidgetKit to redraw. Kept out of AirStatKit so the collectors stay
/// free of UI frameworks.
public enum WidgetCenterReloader {
    public static func reload() {
        WidgetCenter.shared.reloadAllTimelines()
    }
}
