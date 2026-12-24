import UIKit

extension UIApplication {
    /// Ends editing in whatever field has focus (number pads have no return key).
    func dismissKeyboard() {
        sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
