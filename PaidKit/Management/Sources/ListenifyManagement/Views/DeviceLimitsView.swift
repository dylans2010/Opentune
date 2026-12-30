import SwiftUI

struct DeviceLimitsView: View {
    @Environment(ManagementModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AdminPageHeader(
                    title: "Device Limits",
                    subtitle: "Effective plan policy from public.pk_plans.max_devices and device_policy metadata.",
                    isLoading: model.deviceLimits.isLoading
                ) {
                    Task { await model.deviceLimits.load(client: model.client) }
                }
                if let error = model.deviceLimits.error { AdminNotice(text: error, isError: true) }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                    ForEach(model.deviceLimits.plans) { plan in
                        AdminCard {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(plan.name).font(.headline)
                                        Text(plan.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    AdminPill(text: plan.isEnabled == true ? "Enabled" : "Disabled", color: plan.isEnabled == true ? .green : .secondary)
                                }
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: "laptopcomputer.and.iphone")
                                        .foregroundStyle(AdminTint.plan(plan))
                                    Text(plan.limitText).font(.title3.weight(.semibold))
                                }
                                if let policy = plan.devicePolicy {
                                    Text(policy.unit ?? "activated_personal_devices")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                    Text(policy.requiresKeyRedemption == true ? "Requires activation key" : "No paid key required")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Divider()
                                HStack {
                                    Text("Active bindings").font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(plan.activeBindings ?? 0)").font(.callout.weight(.semibold))
                                }
                                HStack {
                                    Text("Max devices").font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(plan.maxDevices ?? 0)").font(.callout.weight(.semibold))
                                }
                            }
                        }
                    }
                }

                if !model.deviceLimits.config.isEmpty {
                    AdminCard {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Related protection policy").font(.headline)
                            ForEach(model.deviceLimits.config) { item in
                                HStack {
                                    Text(item.key).font(.callout.monospaced())
                                    Spacer()
                                    Text(item.value.displayText).font(.callout).textSelection(.enabled)
                                }
                                Divider().opacity(0.4)
                            }
                        }
                    }
                }
            }
        }
        .task { await model.deviceLimits.load(client: model.client) }
    }
}
