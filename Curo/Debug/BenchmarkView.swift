#if DEBUG
import SwiftUI

/// Side-by-side provider comparison.
///
/// Shows both answers without ranking them. No "winner" is computed anywhere:
/// whether a box actually surrounds the intended control is a judgement only a
/// person looking at the screen can make, so the verdict pickers are the only
/// place a result is graded.
struct BenchmarkView: View {

    let runner: BenchmarkRunner
    let providerStore: AIProviderStore

    @State private var goal: String = BenchmarkTask.suite[0].goal
    @State private var selectedTask: String = BenchmarkTask.suite[0].id

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Benchmark").font(.title3.bold())

            taskPicker
            controls

            if let status = runner.statusMessage {
                Text(status).font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
            }

            if !runner.results.isEmpty {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(AIProvider.allCases) { provider in
                        column(for: provider)
                    }
                }
                exportBox
            }
        }
    }

    // MARK: - Task selection

    private var taskPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Task", selection: $selectedTask) {
                ForEach(BenchmarkTask.suite) { task in
                    Text(task.goal).tag(task.id)
                }
            }
            .onChange(of: selectedTask) { _, id in
                if let task = BenchmarkTask.suite.first(where: { $0.id == id }) { goal = task.goal }
            }

            if let task = BenchmarkTask.suite.first(where: { $0.id == selectedTask }) {
                Text("Set up: \(task.setup)")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Expected: \(task.expectedTarget)")
                    .font(.caption)
                    .foregroundStyle(task.targetShouldExist ? Color.secondary : Color.orange)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 10) {
            TextField("Goal", text: $goal).textFieldStyle(.roundedBorder)
            Button("Run both") { runner.run(goal: goal) }
                .disabled(runner.isRunning || goal.isEmpty)
            if runner.isRunning {
                Button("Cancel") { runner.cancel() }
            }
        }
    }

    // MARK: - Results

    @ViewBuilder
    private func column(for provider: AIProvider) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(provider.displayName).font(.headline)
                if !providerStore.isConfigured(provider) {
                    Text("no key").font(.caption).foregroundStyle(.orange)
                }
            }

            if let result = runner.results[provider] {
                Text(result.model).font(.caption).foregroundStyle(.secondary)
                Text(String(format: "%.2fs", result.duration)).font(.caption).foregroundStyle(.secondary)
                Text(result.usage?.summary ?? "usage not reported")
                    .font(.caption).foregroundStyle(.secondary)

                Divider()

                if let error = result.errorMessage {
                    Text(error).foregroundStyle(.red).font(.caption)
                } else if let analysis = result.analysis {
                    field("Task state", analysis.taskState.rawValue)
                    field("Confidence", String(format: "%.2f", analysis.confidence))
                    field("Screen", analysis.screenSummary)
                    field("Goal read as", analysis.goalInterpretation)
                    if let step = analysis.nextStep {
                        field("Instruction", step.instruction)
                        if let target = step.target {
                            field("Target", target.label)
                            let b = target.normalizedBounds
                            field("Bounds", String(
                                format: "x %.3f  y %.3f\nw %.3f  h %.3f",
                                b.minX, b.minY, b.width, b.height
                            ))
                        } else {
                            field("Target", "none located")
                        }
                    }
                    if let message = analysis.message { field("Message", message) }
                }

                Picker("Verdict", selection: Binding(
                    get: { result.verdict },
                    set: { runner.setVerdict($0, for: provider) }
                )) {
                    ForEach(BenchmarkResult.Verdict.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
            } else {
                Text("not run").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.tertiary)
            Text(value).font(.system(.caption, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var exportBox: some View {
        DisclosureGroup("Copyable summary") {
            ScrollView {
                Text(runner.exportSummary)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
        }
    }
}
#endif
