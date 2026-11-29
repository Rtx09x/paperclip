import SwiftUI

// Command Line Tools provide the State wrapper without the newer SwiftUI macro plugin.
typealias ViewState<Value> = SwiftUI.State<Value>
