import SwiftUI
import WidgetKit

@main
struct CadenceLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        RunLiveActivityWidget()
        CadenceHomeWidget()
    }
}
