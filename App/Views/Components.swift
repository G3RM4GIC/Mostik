import SwiftUI
import UIKit

// MARK: - Status

/// Shows at a glance whether texts stay on the device.
struct StatusChip: View {
    @Environment(AppModel.self) private var model
    @State private var showsDetails = false

    var body: some View {
        Button { showsDetails = true } label: {
            // status chip implementation
            Text("Status")
        }
    }
}
