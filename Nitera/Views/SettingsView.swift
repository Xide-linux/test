import SwiftUI
import UIKit
import PartyUI

struct SettingsView: View {
	var body: some View {
		NavigationStack {
			List {
				Section {
					HStack(spacing: 14) {
						AppIcon(image: Image("Logo"))
						VStack(alignment: .leading) {
							Text(AppInfo.appName)
								.font(.title3.weight(.semibold))
							Text("Version \(AppInfo.appVersion) (\(AppInfo.appBuild))")
								.foregroundStyle(.secondary)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
					}
					LinkRow(
						title: "Discord",
						icon: Image("Discord").resizable().renderingMode(.template).scaledToFit(),
						color: Theme.discordBlurple,
						url: Links.discord
					)
					LinkRow(
						title: L("Get a certificate"),
						footer: "nitera.cc",
						icon: Image("NiteraLogo").resizable().scaledToFit(),
						color: Theme.niteraPurple,
						url: Links.nitera
					)
				}

				Section {
					LogsRow()
					NavigationLink { PreferencesView() } label: {
						NavigationLabel(text: L("Preferences"), icon: "slider.horizontal.3", showChevron: false)
					}
				}

				Section {
					LinkCreditCell(name: "Nouvborne", description: L("Nitera developer"), url: "https://github.com/Nouvborne")
					LinkCreditCell(name: "zsign", description: L("Signing engine, by zhlynn and claration"), url: "https://github.com/zhlynn/zsign")
					LinkCreditCell(name: "Jailbreak.party", description: "PartyUI", url: "https://github.com/jailbreakdotparty/PartyUI")
					LinkCreditCell(name: "ZIPFoundation", description: L("IPA unpacking, by Thomas Zoechling"), url: "https://github.com/weichsel/ZIPFoundation")
				} header: {
					HeaderLabel(text: L("Credits"), icon: "heart")
				}
			}
			.navigationTitle("Settings")
			.navigationBarTitleDisplayMode(.large)
		}
	}
}

/// The Settings "Logs" row, isolated so log traffic re-renders only this row
/// instead of the entire Settings list.
private struct LogsRow: View {
	@ObservedObject private var log = AppLog.shared

	var body: some View {
		NavigationLink { LogsView() } label: {
			NavigationLabel(
				text: L("Logs"),
				icon: "terminal",
				footer: log.lines.isEmpty ? "" : "\(log.lines.count) \(L("lines logged"))",
				showChevron: false
			)
		}
	}
}

struct PreferencesView: View {
	@AppStorage("accentColor") private var accentColor = AppAccent.nitera.rawValue
	@AppStorage("customColor") private var customColor: Double = 0
	@AppStorage("useCustomColor") private var useCustomColor = false

	var body: some View {
		List {
			Section {
				ControlRow(title: L("Accent color"), icon: "paintpalette") {
					Picker(L("Accent color"), selection: accentBinding) {
						ForEach(AppAccent.allCases) { accent in
							Text(accent.name).tag(accent)
						}
					}
					.pickerStyle(.menu)
					.labelsHidden()
				}
				ControlRow(title: L("Custom color"), icon: "eyedropper") {
					if useCustomColor {
						Button { useCustomColor = false } label: {
							Text(L("Reset"))
						}
						.buttonStyle(GetButtonStyle())
					}
					ColorPicker("", selection: customColorBinding)
						.labelsHidden()
				}
			} header: {
				HeaderLabel(text: L("Appearance"), icon: "paintbrush")
			}
		}
		.navigationTitle("Preferences")
		.navigationBarTitleDisplayMode(.inline)
	}

	/// Picking a preset accent also drops any custom color.
	private var accentBinding: Binding<AppAccent> {
		Binding(
			get: { AppAccent(rawValue: accentColor) ?? .nitera },
			set: { accent in
				useCustomColor = false
				accentColor = accent.rawValue
			}
		)
	}

	private var customColorBinding: Binding<Color> {
		Binding(
			get: { Color(hue: customColor, saturation: 0.75, brightness: 0.9) },
			set: { newColor in
				var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
				UIColor(newColor).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
				customColor = hue
				useCustomColor = true
			}
		)
	}
}

/// Everything this launch logged (imports, zsign output, installs) in one card.
struct LogsView: View {
	@ObservedObject private var log = AppLog.shared

	var body: some View {
		List {
			Section {
				TerminalHeader(text: L("Logs"), icon: "terminal")
				if log.lines.isEmpty {
					Text("No activity yet.")
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.frame(maxWidth: .infinity)
						.padding(.vertical, 20)
				} else {
					ForEach(Array(log.lines.enumerated()), id: \.offset) { _, line in
						Text(line)
							.font(.caption2.monospaced())
							.foregroundStyle(.secondary)
							.textSelection(.enabled)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
				}
			}
		}
		.navigationTitle("Logs")
		.navigationBarTitleDisplayMode(.large)
		.toolbar {
			ToolbarItemGroup(placement: .navigationBarTrailing) {
				Button {
					UIPasteboard.general.string = log.text
					haptic(.success)
				} label: {
					ToolbarLabel(L("Copy"), icon: "doc.on.doc")
				}
				.disabled(log.lines.isEmpty)
				Button(role: .destructive) { log.clear() } label: {
					ToolbarLabel(L("Clear"), icon: "trash")
				}
				.disabled(log.lines.isEmpty)
			}
		}
	}
}
