#if DEBUG
import SwiftUI

/// Development-only surface for exercising the selected provider independently
/// of the overlay:
/// enter a goal, capture, send, and inspect both the raw structured response and
/// the parsed `ScreenAnalysis`.
///
/// Never displays or accepts the API key — only whether one was found and where.
struct ProviderDiagnosticsView: View {

    let model: ScreenDiagnosticsModel
    @State private var goal: String = "Find the login button"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Provider").font(.title3.bold())

            Picker("Provider", selection: Binding(
                get: { model.provider },
                set: { model.provider = $0 }
            )) {
                ForEach(AIProvider.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }
            .pickerStyle(.segmented)

            configurationRows

            HStack(spacing: 10) {
                TextField("Goal", text: $goal)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                Button("Capture & analyse", action: send)
                    .disabled(model.isAnalyzing || goal.isEmpty)
                if model.isAnalyzing {
                    Button("Cancel") { model.cancelAnalysis() }
                }
            }

            if model.isAnalyzing {
                Text(model.analysisPhaseLabel)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if let error = model.analysisError {
                Text(error).foregroundStyle(.red).font(.system(.body, design: .monospaced))
            }

            if let analysis = model.analysis {
                parsed(analysis)
            }

            requestTelemetry

            interactionCounters

            if let raw = model.rawResponseJSON {
                DisclosureGroup("Raw structured response") {
                    ScrollView {
                        Text(raw)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 200)
                }
            }
        }
    }

    private var configurationRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            row("Model", model.modelIdentifier)
            // §5: visible here, never in the normal UI. One central source —
            // `OpenAIReasoningEffort` — so this can only ever disagree with the
            // request if the environment override changed mid-session.
            if model.provider == .openAI {
                row("Reasoning", OpenAIReasoningEffort.resolved().rawValue)
            }
            row("API key", APIKeyProvider.sourceDescription(for: model.provider))
            row("Confidence threshold", String(format: "%.2f", model.confidenceThreshold))
        }
    }

    @ViewBuilder
    private func parsed(_ analysis: ScreenAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Parsed analysis").font(.headline)
            row("Task state", analysis.taskState.rawValue)
            // §30: the technical state lives here and nowhere else. The user
            // sees only the next step, in the same voice as any other.
            row("Previous outcome", analysis.previousOutcome.map(\.rawValue) ?? "— (no previous action)")
            row("Screen summary", analysis.screenSummary)
            row("Goal interpretation", analysis.goalInterpretation)
            row("Confidence", String(format: "%.2f", analysis.confidence))
            row("Actionable", analysis.isActionable(threshold: model.confidenceThreshold) ? "yes" : "no")
            row("Duration", String(format: "%.0f ms", analysis.duration * 1000))
            if let message = analysis.message { row("Message", message) }

            if let step = analysis.nextStep {
                Text("Next step").font(.headline).padding(.top, 6)
                row("Interaction", step.interaction.rawValue)
                row("Instruction", step.instruction)

                if let target = step.target {
                    row("Target label", target.label)
                    row("Semantic", target.semanticDescription)
                    row("Normalised", format(target.normalizedBounds))
                    if let capture = model.capture {
                        let pixels = target.imagePixelFrame(in: capture.pixelSize)
                        let centre = target.imagePixelCentre(in: capture.pixelSize)
                        row("Image pixels", format(pixels))
                        row("Centre (px)", String(format: "%.0f, %.0f", centre.x, centre.y))

                        // The end of the chain: where this lands on the desktop.
                        // Shown only; nothing is drawn and nothing is clicked.
                        let mapper = capture.coordinateMapper(
                            primaryDisplayHeight: model.displayManager.primaryDisplayHeight
                        )
                        let global = mapper.globalPoint(fromImagePixel: centre)
                        row("Global CG", String(format: "%.0f, %.0f", global.x, global.y))
                    }
                } else {
                    row("Target", "none located")
                }

                if step.interaction == .drag {
                    dragRows(step)
                }
            }
        }
    }

    /// Both anchors of a drag, and whether Curo would actually draw a path
    /// between them. `Path: invalid` is the visible signal that guidance fell
    /// back to a single anchor rather than inventing a destination.
    @ViewBuilder
    private func dragRows(_ step: ScreenAnalysis.NextStep) -> some View {
        Text("Drag").font(.headline).padding(.top, 6)

        if let endTarget = step.endTarget {
            row("End label", endTarget.label)
            row("End normalised", format(endTarget.normalizedBounds))

            if let capture = model.capture {
                let mapper = capture.coordinateMapper(
                    primaryDisplayHeight: model.displayManager.primaryDisplayHeight
                )
                let startCentre = step.target?.imagePixelCentre(in: capture.pixelSize)
                let endCentre = endTarget.imagePixelCentre(in: capture.pixelSize)

                if let startCentre {
                    let startGlobal = mapper.globalPoint(fromImagePixel: startCentre)
                    row("Start global CG", String(format: "%.0f, %.0f", startGlobal.x, startGlobal.y))
                }
                let endGlobal = mapper.globalPoint(fromImagePixel: endCentre)
                row("End global CG", String(format: "%.0f, %.0f", endGlobal.x, endGlobal.y))

                // Same display for both anchors is what makes the path drawable.
                row("Start display", mapper.containsGlobalPoint(
                    startCentre.map { mapper.globalPoint(fromImagePixel: $0) } ?? endGlobal
                ) ? "\(capture.display.id)" : "off this display")
                row("End display", mapper.containsGlobalPoint(endGlobal)
                    ? "\(capture.display.id)" : "off this display")

                // The authoritative answer: build the presentation Curo would
                // actually show and report whether it carries a path.
                let presentation = GuidancePresentation.make(
                    analysis: ScreenAnalysis(
                        taskState: .needsAction,
                        screenSummary: "", goalInterpretation: "",
                        nextStep: step, confidence: 1,
                        message: nil, modelIdentifier: "", duration: 0
                    ),
                    capture: capture,
                    mapper: mapper,
                    cursorGlobalPoint: nil
                )
                row("Path", presentation?.isDragGuidance == true
                    ? "valid" : "invalid — single-anchor fallback")

                if let presentation, let endFrame = presentation.endTargetFrame {
                    let start = CGPoint(x: presentation.targetFrame.midX,
                                        y: presentation.targetFrame.midY)
                    let end = CGPoint(x: endFrame.midX, y: endFrame.midY)
                    row("Path length", String(format: "%.0f pt", hypot(end.x - start.x, end.y - start.y)))

                    let placement = BubblePlacement.place(
                        startFrame: presentation.targetFrame,
                        endFrame: endFrame,
                        bubbleSize: CGSize(
                            width: GuidanceBubbleView.width,
                            height: GuidanceBubbleView.estimatedHeight(for: step.instruction)
                        ),
                        displaySize: presentation.displayBounds.size
                    )
                    row("Bubble placement", "\(placement.side) · \(format(placement.frame))")
                }
            }
        } else {
            row("End target", "none — no path will be drawn")
            row("Path", "invalid — single-anchor fallback")
        }
    }

    /// Timing and token cost of recent requests. In memory, never transmitted.
    @ViewBuilder
    private var requestTelemetry: some View {
        let metrics = RequestMetrics.shared
        DisclosureGroup("Request telemetry (\(metrics.count) requests)") {
            VStack(alignment: .leading, spacing: 4) {
                if let last = metrics.last {
                    Text("Last request").font(.subheadline.bold()).padding(.top, 2)
                    row("Model", last.model)
                    row("Reasoning", last.reasoningEffort)
                    row("Total", String(format: "%.2f s", last.totalSeconds))
                    row("Input tokens", "\(last.inputTokens ?? -1)")
                    row("Cached input", "\(last.cachedInputTokens ?? 0)")
                    row("Billed input", "\(last.uncachedInputTokens ?? -1)")
                    row("Output tokens", "\(last.outputTokens ?? -1)")
                    row("Reasoning tokens", "\(last.reasoningTokens ?? -1)")
                }

                if metrics.count > 0 {
                    Text("Across \(metrics.count) requests").font(.subheadline.bold()).padding(.top, 6)
                    row("Avg total", String(format: "%.2f s", metrics.averageSeconds))
                    row("Avg input", String(format: "%.0f", metrics.averageInputTokens))
                    row("Avg cached", String(format: "%.0f", metrics.averageCachedTokens))
                    row("Cache hit rate", String(format: "%.0f%%", metrics.cacheHitRate * 100))
                    row("Avg output", String(format: "%.0f", metrics.averageOutputTokens))
                    row("Avg reasoning", String(format: "%.0f", metrics.averageReasoningTokens))

                    // §21/§22: shown only when rates have been supplied. Curo
                    // does not know OpenAI's prices and will not guess them.
                    if let perRequest = metrics.averageCost {
                        row("Est. per request", String(format: "$%.5f", perRequest))
                        row("Est. short task (2)", String(format: "$%.5f", metrics.estimatedCost(requests: 2) ?? 0))
                        row("Est. medium task (5)", String(format: "$%.5f", metrics.estimatedCost(requests: 5) ?? 0))
                        row("Est. long task (10)", String(format: "$%.5f", metrics.estimatedCost(requests: 10) ?? 0))
                        Text("Estimates use rates from CURO_PRICE_* — verify against current pricing.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Set CURO_PRICE_INPUT / CURO_PRICE_OUTPUT (USD per 1M tokens) for cost estimates.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Button("Reset telemetry") { metrics.reset() }.padding(.top, 4)
            }
        }
    }

    /// Local tally of guided interaction types — the evidence that decides
    /// whether drag coordinates are worth building. In memory only; nothing is
    /// stored or sent.
    @ViewBuilder
    private var interactionCounters: some View {
        let metrics = InteractionMetrics.shared
        DisclosureGroup("Interaction counters (\(metrics.total) guided steps)") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(metrics.summaryLines, id: \.label) { line in
                    row(line.label, "\(line.count)")
                }
                if metrics.total > 0 {
                    row("Non-click share", String(format: "%.0f%%", metrics.nonClickShare * 100))
                }
                ForEach(metrics.unrecognised.sorted(by: { $0.key < $1.key }), id: \.key) { entry in
                    row("unrecognised '\(entry.key)'", "\(entry.value)")
                }
                Button("Reset counters") { metrics.reset() }
                    .padding(.top, 4)
            }
        }
    }

    private func send() {
        Task { await model.analyze(goal: goal) }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 170, alignment: .leading)
            Text(value)
                .font(.system(.body, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func format(_ rect: CGRect) -> String {
        String(format: "x %.3f  y %.3f  w %.3f  h %.3f",
               rect.minX, rect.minY, rect.width, rect.height)
    }
}
#endif
