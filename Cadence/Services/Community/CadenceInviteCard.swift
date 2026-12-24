import UIKit

/// Branded invite card attached to Messages (logo + title + code).
enum CadenceInviteCard {
    static func image(code: String, fromName: String) -> UIImage {
        let size = CGSize(width: 900, height: 540)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let navy = UIColor(red: 0.00, green: 0.12, blue: 0.18, alpha: 1)
            let scarlet = UIColor(red: 0.58, green: 0.00, blue: 0.00, alpha: 1)
            let gold = UIColor(red: 0.79, green: 0.66, blue: 0.35, alpha: 1)
            navy.setFill()
            ctx.fill(rect)

            let stripe = CGRect(x: 0, y: 0, width: 18, height: size.height)
            scarlet.setFill()
            ctx.fill(stripe)

            let logo = UIImage(named: CadenceBrand.markImageName)
            let logoRect = CGRect(x: 56, y: 48, width: 96, height: 96)
            if let logo {
                logo.draw(in: logoRect)
            } else {
                gold.setStroke()
                ctx.cgContext.setLineWidth(3)
                ctx.cgContext.strokeEllipse(in: logoRect.insetBy(dx: 8, dy: 8))
            }

            let title = "CADENCE" as NSString
            title.draw(
                in: CGRect(x: 168, y: 58, width: 680, height: 44),
                withAttributes: [
                    .font: obrazec(34),
                    .foregroundColor: UIColor.white,
                    .kern: 4
                ]
            )
            let who = fromName.trimmingCharacters(in: .whitespacesAndNewlines)
            let subtitle = ((who.isEmpty ? "A teammate" : who) + " invited you") as NSString
            subtitle.draw(
                in: CGRect(x: 168, y: 104, width: 680, height: 36),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 22, weight: .regular),
                    .foregroundColor: gold
                ]
            )

            let card = CGRect(x: 56, y: 180, width: size.width - 112, height: 220)
            UIColor.white.withAlphaComponent(0.08).setFill()
            let path = UIBezierPath(roundedRect: card, cornerRadius: 20)
            path.fill()
            gold.withAlphaComponent(0.45).setStroke()
            path.lineWidth = 2
            path.stroke()

            ("Invite code" as NSString).draw(
                in: CGRect(x: 80, y: 204, width: card.width - 48, height: 28),
                withAttributes: [
                    .font: obrazec(18),
                    .foregroundColor: gold,
                    .kern: 2
                ]
            )
            (code as NSString).draw(
                in: CGRect(x: 80, y: 240, width: card.width - 48, height: 72),
                withAttributes: [
                    .font: obrazec(56),
                    .foregroundColor: UIColor.white
                ]
            )
            ("Open Cadence → Friends → Enter code" as NSString).draw(
                in: CGRect(x: 80, y: 328, width: card.width - 48, height: 40),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 20, weight: .regular),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.75)
                ]
            )

            ("Cadence is not an official Department of War or Department of Defense product." as NSString).draw(
                in: CGRect(x: 56, y: 430, width: size.width - 112, height: 70),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 16, weight: .regular),
                    .foregroundColor: UIColor.white.withAlphaComponent(0.45)
                ]
            )
        }
    }

    private static func obrazec(_ size: CGFloat) -> UIFont {
        let names = ["Obrazec2.0-Bold", "Obrazec 2.0", "Obrazec2.0", "Obrazec-2.0"]
        for name in names {
            if let font = UIFont(name: name, size: size) {
                return font
            }
        }
        return .systemFont(ofSize: size, weight: .semibold)
    }
}
