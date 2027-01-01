import ModivCore
import SwiftUI

/// Each switch records an explicit user choice for one module and operation.
struct BrokerGrantsSettingsView: View {
    @ObservedObject var host: PluginHost
    let lang: ResolvedLanguage
    @State private var revision = 0
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("privacy.permissions_title", lang: lang)).font(.headline)
            Text(L10n.t("privacy.permissions_desc", lang: lang))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(host.installedPlugins.values.sorted { $0.manifest.name < $1.manifest.name }) { record in
                let operations = host.availableBrokerOperations(pluginID: record.id).sorted()
                if !operations.isEmpty {
                    DisclosureGroup(record.manifest.name) {
                        ForEach(operations, id: \.self) { operation in
                            Toggle(BrokerOperationStrings.title(for: operation, language: lang), isOn: Binding(
                                    get: {
                                        _ = revision
                                        return host.brokerGrants(pluginID: record.id).contains(operation)
                                    },
                                    set: { enabled in
                                        var grants = host.brokerGrants(pluginID: record.id)
                                        if enabled { grants.insert(operation) } else { grants.remove(operation) }
                                        do {
                                            try host.setBrokerGrants(pluginID: record.id, operations: grants)
                                            if record.id == FlagshipCatalog.netGuardID && record.state == .active &&
                                                !FlagshipStudioRouter.shared.isCoreDelegatedToDaemon {
                                                NetGuardFlagshipModule().activate(host: host)
                                            }
                                            CoreDaemonController.shared.scheduleSyncNotification(pluginID: record.id)
                                            error = nil
                                        } catch {
                                            self.error = error.localizedDescription
                                        }
                                        revision &+= 1
                                    }
                                ))
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
        }
        .padding(14)
        .elevatedCard(16)
    }
}
