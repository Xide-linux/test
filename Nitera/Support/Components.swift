import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PartyUI

// Glue between Nitera and PartyUI. PartyUI supplies every component; this
// file only covers what its API leaves to the host app.

// MARK: - Localization

/// PartyUI's components take plain `String`s, so anything handed to them is
/// resolved here. English-only for now; a string catalog slots in later.
func L(_ key: String) -> String {
	NSLocalizedString(key, comment: "")
}

// MARK: - Alerts and haptics

// PartyUI's Alertinator and Haptic are @MainActor. These hop there, so call
// sites (including completion handlers off the main queue) stay one-liners.

func showAlert(_ title: String, _ message: String) {
	Task { @MainActor in Alertinator.shared.alert(title: title, body: message) }
}

/// A default action plus Cancel (or just the action when `showCancel` is off).
func confirm(_ title: String, _ message: String, actionLabel: String, showCancel: Bool = true, perform: @escaping @MainActor () -> Void) {
	Task { @MainActor in
		Alertinator.shared.alert(title: title, body: message, showCancel: showCancel, actionLabel: actionLabel) {
			Task { @MainActor in perform() }
		}
	}
}

func haptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
	Task { @MainActor in Haptic.shared.notify(type) }
}

/// Single text field prompt; `completion` gets nil on Cancel and always runs
/// on the main actor (Alertinator calls back from a detached task).
func prompt(_ title: String, placeholder: String, text: String, completion: @escaping @MainActor (String?) -> Void) {
	Task { @MainActor in
		Alertinator.shared.prompt(title: title, placeholder: placeholder, text: text) { value in
			await MainActor.run { completion(value) }
		}
	}
}

// MARK: - UIKit screens

/// The controller on top of everything (sheets included), to present from.
@MainActor
private func topViewController() -> UIViewController? {
	guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
	      let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first,
	      var top = window.rootViewController else { return nil }
	while let presented = top.presentedViewController { top = presented }
	return top
}

/// UIKit's file picker in copy mode. SwiftUI's fileImporter opens files in
/// place, and in self-signed apps tapping a file there does nothing. The copy
/// lands in tmp/<bundle id>-Inbox; delete it once used.
@MainActor
func pickFile(_ types: [UTType], then completion: @escaping (URL) -> Void) {
	guard let top = topViewController() else { return }
	let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
	let delegate = FilePickerDelegate(completion)
	FilePickerDelegate.current = delegate
	picker.delegate = delegate
	top.present(picker, animated: true)
}

@MainActor
private final class FilePickerDelegate: NSObject, UIDocumentPickerDelegate {
	/// The picker holds its delegate weakly; this keeps the open one alive.
	static var current: FilePickerDelegate?
	private let completion: (URL) -> Void

	init(_ completion: @escaping (URL) -> Void) {
		self.completion = completion
	}

	func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
		Self.current = nil
		if let url = urls.first { completion(url) }
	}

	func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
		Self.current = nil
	}
}

/// Share sheet for a file. PartyUI's `presentShareSheet` leaves the iPad
/// popover unanchored, which crashes there.
@MainActor
func share(_ url: URL) {
	guard let top = topViewController() else { return }
	let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
	if let popover = controller.popoverPresentationController {
		popover.sourceView = top.view
		popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
		popover.permittedArrowDirections = []
	}
	top.present(controller, animated: true)
}

// MARK: - Layout

extension View {
	/// Row hosting a PartyUI card (alert, text field, button): PartyUI's row
	/// insets, no separator and no row fill.
	func cardRow() -> some View {
		listRowInsets(EdgeInsets.sectionInsets)
			.listRowSeparator(.hidden)
			.listRowBackground(Color.clear)
	}

	/// The one action of a screen: PartyUI's `ToolbarLabel` (a glass icon on
	/// iOS 26, text before that) in the top-right, swapped for a spinner while
	/// `isBusy`. Absent entirely while `visible` is off.
	func toolbarAction(_ label: String, icon: String = "checkmark", visible: Bool = true, isEnabled: Bool = true, isBusy: Bool = false, action: @escaping () -> Void) -> some View {
		toolbar {
			if visible {
				ToolbarItem(placement: .navigationBarTrailing) {
					if isBusy {
						ProgressView()
					} else {
						Button(action: action) {
							ToolbarLabel(label, icon: icon)
						}
						.disabled(!isEnabled)
					}
				}
			}
		}
	}
}

/// A `NavigationLabel`-shaped row that opens `url`, with a tinted icon
/// (NavigationLabel only takes SF Symbols and paints them `.label`).
struct LinkRow<Icon: View>: View {
	let title: String
	var footer: String = ""
	let icon: Icon
	let color: Color
	let url: URL
	@Environment(\.openURL) private var openURL

	var body: some View {
		Button { openURL(url) } label: {
			HStack(spacing: 10) {
				icon
					.foregroundStyle(color)
					.frame(width: 22, height: 22)
				VStack(alignment: .leading) {
					Text(title)
						.foregroundStyle(Color(.label))
					if !footer.isEmpty {
						Text(footer)
							.font(.footnote)
							.foregroundStyle(.secondary)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
	}
}

/// Row with a leading icon, a title and a trailing control (picker, color well).
struct ControlRow<Control: View>: View {
	let title: String
	let icon: String
	@ViewBuilder let control: Control

	var body: some View {
		HStack(spacing: 10) {
			Image(systemName: icon)
				.frame(width: 22, height: 22, alignment: .center)
			Text(title)
				.frame(maxWidth: .infinity, alignment: .leading)
			control
		}
	}
}

// MARK: - Formatting

/// "Expires in 12 days" plus a traffic-light color for certificate and
/// signature lifetimes.
func expiryDescription(_ date: Date) -> (text: String, color: Color) {
	let interval = date.timeIntervalSinceNow
	guard interval > 0 else { return (L("Expired"), Theme.destructive) }
	let days = Int(interval / 86_400)
	let text: String
	switch days {
	case 0: text = L("Expires today")
	case 1: text = L("Expires tomorrow")
	default: text = "\(L("Expires in")) \(days) \(L("days"))"
	}
	let color: Color = days < 7 ? Theme.destructive : (days < 30 ? Theme.caution : Theme.affirmative)
	return (text, color)
}

extension String {
	/// nil for empty or whitespace-only strings.
	var nonEmpty: String? {
		let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.isEmpty ? nil : trimmed
	}
}
