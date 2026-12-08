import OpenAuthKit
import SwiftUI

enum SocialDestination: Hashable {
    case hub
    case account
    case profile(userID: String)
    case friends
    case messages
    case conversation(id: String)
    case sharedPlaylists
    case sharedPlaylistSession(id: String)
    case collaborativePlaylists
    case collaborativePlaylist(id: String)
    case blend
    case blendDetail(id: String)
    case musicRooms
    case musicRoomDetail(id: String)
    case groupDiscovery
    case groupDiscoverySession(id: String)
    case musicDrop
    case invitations
    case notifications
    case settings
}

struct SocialDestinationView: View {
    @EnvironmentObject private var authManager: OpenAuthManager
    let destination: SocialDestination

    var body: some View {
        switch destination {
        case .hub:
            OpenAuthGate(featureName: "Social", systemImage: "person.2.fill") {
                SocialHubView().whatsNew(.social)
            }
        case .account:
            if authManager.isAuthenticated {
                SocialAccountView()
            } else {
                OpenTuneAccountBoard()
            }
        case .profile(let userID):
            OpenAuthGate(featureName: "Profiles", systemImage: "person.crop.circle") {
                SocialProfileView(userID: userID)
            }
        case .friends:
            OpenAuthGate(featureName: "Friends", systemImage: "person.2.fill") {
                SocialFriendsView()
            }
        case .messages:
            OpenAuthGate(featureName: "Messages", systemImage: "bubble.left.and.bubble.right.fill") {
                SocialMessagesView()
            }
        case .conversation(let id):
            OpenAuthGate(featureName: "Messages", systemImage: "bubble.left.and.bubble.right.fill") {
                SocialConversationView(conversationId: id)
            }
        case .sharedPlaylists:
            OpenAuthGate(featureName: "Shared Playlists", systemImage: "music.note.list") {
                SocialSharedPlaylistsView()
            }
        case .sharedPlaylistSession(let id):
            OpenAuthGate(featureName: "Shared Playlists", systemImage: "music.note.list") {
                SocialSharedPlaylistSessionView(sessionId: id)
            }
        case .collaborativePlaylists:
            OpenAuthGate(featureName: "Collaborative Playlists", systemImage: "music.note.list") {
                SocialCollaborativePlaylistsView()
            }
        case .collaborativePlaylist(let id):
            OpenAuthGate(featureName: "Collaborative Playlists", systemImage: "music.note.list") {
                SocialCollaborativePlaylistDetailView(playlistId: id)
            }
        case .blend:
            OpenAuthGate(featureName: "Blend", systemImage: "circle.lefthalf.filled") {
                SocialBlendView()
            }
        case .blendDetail(let id):
            OpenAuthGate(featureName: "Blend", systemImage: "circle.lefthalf.filled") {
                SocialBlendDetailView(blendId: id)
            }
        case .musicRooms:
            OpenAuthGate(featureName: "Music Rooms", systemImage: "person.3.fill") {
                SocialMusicRoomsView()
            }
        case .musicRoomDetail(let id):
            OpenAuthGate(featureName: "Music Rooms", systemImage: "person.3.fill") {
                SocialMusicRoomDetailView(roomId: id)
            }
        case .groupDiscovery:
            OpenAuthGate(featureName: "Group Discovery", systemImage: "sparkles") {
                SocialGroupDiscoveryView()
            }
        case .groupDiscoverySession(let id):
            OpenAuthGate(featureName: "Group Discovery", systemImage: "sparkles") {
                SocialGroupDiscoverySessionView(sessionId: id)
            }
        case .musicDrop:
            OpenAuthGate(featureName: "Music Drop", systemImage: "dot.radiowaves.left.and.right") {
                SocialMusicDropView()
            }
        case .invitations:
            OpenAuthGate(featureName: "Invitations", systemImage: "envelope.fill") {
                SocialInvitationsView()
            }
        case .notifications:
            OpenAuthGate(featureName: "Notifications", systemImage: "bell.fill") {
                SocialNotificationsView()
            }
        case .settings:
            SocialSettingsView()
        }
    }
}
