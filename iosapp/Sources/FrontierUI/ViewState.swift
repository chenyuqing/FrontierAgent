import SwiftUI

// Explicitly use the stable property wrapper. Some command-line SDKs export
// the newer @State macro without shipping its compiler plugin.
typealias ViewState<Value> = SwiftUI.State<Value>
