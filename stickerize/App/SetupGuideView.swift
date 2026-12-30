import StickerizeKit
import SwiftUI

struct SetupGuideView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var suggestions = StickerPreferences.suggestionsEnabled
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            List {
                VStack(spacing: 8) {
                    Image("StickerArt").resizable().scaledToFit().frame(width: 68, height: 68)
                        .background(LinearGradient(colors: [.orange, .accentColor, .purple],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityHidden(true)
                    Text("Your stickers in chat").font(.title2.bold())
                    Text("Use the Stickers drawer in Messages, or add the keyboard for other chats.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))

                keyboardAccess
                privacy
                settings

                Section("More help") {
                    Link(destination: URL(string: "https://stickerize.country/support/")!) {
                        Label("Stickerize support", systemImage: "questionmark.circle")
                    }
                    .accessibilityIdentifier("setup.support")
                    NavigationLink { sharing } label: { Label("Sharing stickers", systemImage: "square.and.arrow.up") }
                    NavigationLink {
                        LocalDocument(title: "Third-party notices", resource: "libwebp-LICENSE")
                    } label: {
                        Label("Third-party notices", systemImage: "doc.text")
                    }
                    .accessibilityIdentifier("setup.licenses")
                }
                Section("Storage") {
                    switch library.store.location {
                    case let .appGroup(identifier):
                        LabeledContent("Shared library", value: identifier)
                    case .local:
                        StorageWarning()
                    }
                    LabeledContent("Stickers", value: "\(library.stickers.count)")
                    LabeledContent("Folders", value: "\(library.library.folders.count)")
                }
            }
            .navigationTitle("Keyboard setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("setup.done")
                }
            }
            .alert("Couldn’t update suggestions", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The keyboard needs its shared library to save this setting. Please try again.")
            }
        }
    }

    private var keyboardAccess: some View {
        Section {
            #if DEBUG && STICKERIZE_PICKER_ONLY
            Label("Sticker-only build", systemImage: "face.smiling")
            #else
            LabeledContent {
                Text("No Full Access needed").font(.subheadline)
            } label: {
                Label("Typing", systemImage: "keyboard")
            }
            #endif
            LabeledContent {
                Text("Needs Full Access").font(.subheadline)
            } label: {
                Label("Copy images", systemImage: "doc.on.doc")
            }
        } header: {
            Text("Keyboard access")
        } footer: {
            #if DEBUG && STICKERIZE_PICKER_ONLY
            Text("You can browse without Full Access. Switch keyboards with the globe to type.")
            #else
            Text("Tap ABC to type, then Stickers to return. You can type and browse without Full Access.")
            #endif
        }
    }

    private var privacy: some View {
        Section {
            Toggle(isOn: Binding(get: { suggestions }, set: { value in
                do {
                    try StickerPreferences.setSuggestionsEnabled(value, notifying: library.store)
                    suggestions = value
                } catch {
                    suggestions = StickerPreferences.suggestionsEnabled
                    saveFailed = true
                }
            })) {
                Label("Suggest as I type", systemImage: "wand.and.stars")
            }.accessibilityIdentifier("setup.suggestions")
            NavigationLink {
                LocalDocument(title: "Privacy policy", resource: "PrivacyPolicy")
            } label: {
                Label("Privacy policy", systemImage: "hand.raised")
            }.accessibilityIdentifier("setup.privacy")
        } header: {
            Text("Privacy")
        } footer: {
            Text("When suggestions are on, the keyboard uses text before the cursor to find matches on this device. It never sends that text to a server.")
        }
    }

    private var settings: some View {
        Section {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Text("Open Settings").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 7)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        } footer: {
            Text("Go to Settings › General › Keyboard › Keyboards › Add New Keyboard and choose Stickerize. To copy images, select Stickerize there and turn on Allow Full Access. Switch with the globe, tap a sticker and paste it into a chat that accepts images.")
        }
    }

    private var sharing: some View {
        List {
            Section {
                Step(number: 1, text: "At the top of your library, tap + › Export Collection. Save the ZIP to Files or send it with AirDrop.")
                Step(number: 2, text: "In Stickerize, tap + › Files or Choose Files, pick the ZIP and confirm Import Collection.")
            } header: {
                Label("Share or Back Up Your Collection", systemImage: "doc.zipper")
            } footer: {
                Text("Anyone with the ZIP can read all your stickers, names and folders. Importing skips duplicates and keeps existing edits.")
            }

            Section {
                Step(number: 1, text: "In any app, open the emoji keyboard and tap Stickers. Stickerize has its own tab there.")
                Step(number: 2, text: "In Messages, tap + and choose Stickers, then Stickerize. Tap a sticker to add it, or touch and hold to peel it onto a message.")
                Step(number: 3, text: "Tap the name at the top to show one folder, or the magnifying glass to search by name, emoji or folder.")
            } header: {
                Label("Messages and the Emoji Keyboard", systemImage: "message")
            } footer: {
                Text("New stickers appear there as soon as you save them. In apps other than Messages, a sticker is inserted as an image where the app accepts images.")
            }

            Section {
                Step(number: 1, text: "Tap Select, choose 3 to 30 stickers, then tap Add to… › WhatsApp (or up to 120 for Telegram).")
                Step(number: 2, text: "Confirm in WhatsApp or Telegram. The pack then lives in that app's own sticker picker.")
            } header: {
                Label("WhatsApp and Telegram Packs", systemImage: "square.and.arrow.up.on.square")
            }

            Section {
                Step(number: 1, text: "Open a sticker and tap Save to Photos, or tap Select, choose several, then Add to… › Save to Photos.")
                Step(number: 2, text: "In Photos, open it, touch and hold the subject, then tap Add Sticker. iOS cuts the subject out again, so very thin parts may be trimmed.")
                Step(number: 3, text: "Send it from your own stickers in the Stickers drawer. People you send it to can touch and hold it and tap Save to Stickers, or Sticker Details › Save if it was placed on a message (iOS 17.2 or later).")
            } header: {
                Label("Stickers Friends Can Save", systemImage: "photo.on.rectangle")
            } footer: {
                Text("Apps can't add to your iPhone's sticker library directly; this is the way iOS offers. iOS lets people save only stickers made on the sender's iPhone: for a sticker sent from the Stickerize tab, Sticker Details only shows which app it came from.")
            }
        }
        .navigationTitle("Sharing stickers")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LocalDocument: View {
    let title: LocalizedStringKey
    let resource: String

    var body: some View {
        ScrollView {
            if let url = Bundle.main.url(forResource: resource, withExtension: "txt"),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                Text(verbatim: text).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("document.body")
                    .padding()
            } else {
                ContentUnavailableView("Document unavailable", systemImage: "doc.text")
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct Step: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.callout.monospacedDigit().bold())
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.accentColor))
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }
}
