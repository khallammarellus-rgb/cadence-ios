import SwiftUI

struct NotificationInboxView: View {
    @ObservedObject private var store = NotificationInboxStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if store.isLoading && store.items.isEmpty {
                    ProgressView("Loading…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.items.isEmpty {
                    ContentUnavailableView(
                        "No notifications",
                        systemImage: "bell.slash",
                        description: Text("Friend activity, requests, and organization updates will show up here.")
                    )
                } else {
                    List {
                        ForEach(store.items) { item in
                            Button {
                                Task { await store.open(item) }
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Circle()
                                        .fill(isUnread(item) ? CadenceTheme.tint : Color.clear)
                                        .frame(width: 8, height: 8)
                                        .padding(.top, 6)

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.title)
                                            .font(.subheadline.weight(isUnread(item) ? .semibold : .regular))
                                            .foregroundStyle(CadenceTheme.primaryText)
                                        Text(item.body)
                                            .font(.caption)
                                            .foregroundStyle(CadenceTheme.mutedText)
                                            .multilineTextAlignment(.leading)
                                        Text(kindLabel(item.kind))
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(CadenceTheme.gold)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(CadenceTheme.fieldFill)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Inbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(CadenceTheme.primaryText)
                }
                ToolbarItem(placement: .primaryAction) {
                    if store.unreadCount > 0 {
                        Button("Mark all read") {
                            Task { await store.markAllRead() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CadenceTheme.gold)
                    }
                }
            }
            .toolbarBackground(CadenceTheme.charcoal.opacity(0.92), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .task {
                NotificationService.shared.clearDeliveredNotifications()
                await store.refresh()
                // Opening inbox clears the profile badge.
                await store.markAllReadAndClearBadge()
            }
            .refreshable { await store.refresh() }
            .onAppear {
                NotificationService.shared.clearDeliveredNotifications()
            }
        }
    }

    private func isUnread(_ item: RemoteNotification) -> Bool {
        item.readAt == nil || item.readAt?.isEmpty == true
    }

    private func kindLabel(_ kind: String) -> String {
        switch kind {
        case "friend_request": return "Friend request"
        case "friend_run_completed": return "Friend activity"
        default:
            if kind.hasPrefix("org") { return "Organization" }
            return kind.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
