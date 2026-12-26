import SwiftUI

// Use the property wrapper on Command Line Tools installations that don't
// ship the SwiftUIMacros plugin provided by Xcode.
typealias ViewState<Value> = SwiftUI.State<Value>
