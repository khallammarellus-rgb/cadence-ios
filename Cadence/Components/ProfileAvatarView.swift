import SwiftUI
import UIKit

struct ProfileAvatarView: View {
    let imageData: Data?
    let name: String
    var size: CGFloat = 40

    var body: some View {
        Group {
            if let imageData, let uiImage = UIImage(data: imageData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [CadenceTheme.navyLight, CadenceTheme.navy],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Text(initials)
                        .font(.system(size: size * 0.34, weight: .bold, design: .rounded))
                        .foregroundStyle(CadenceTheme.iconAccent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(CadenceTheme.borderAccent.opacity(0.45), lineWidth: 1))
    }

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap(\.first)
        if letters.isEmpty {
            return String(name.prefix(1)).uppercased()
        }
        return letters.map { String($0).uppercased() }.joined()
    }
}