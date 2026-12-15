import SwiftUI

struct WorkshopAuthor: View {
    let credit: WorkshopCredit

    var body: some View {
        HStack(spacing: 8) {
            if let url = credit.authorURL { Link(destination: url) { Text(verbatim: credit.author) } }
            else { Text(verbatim: credit.author) }
            Link("KuroCat 工坊", destination: AppLinks.fromApp(WorkshopCredit.site))
        }
        .font(.caption)
        .foregroundStyle(Palette.secondary)
    }
}
