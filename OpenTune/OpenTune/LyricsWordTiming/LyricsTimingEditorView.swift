import OpenTuneCore
import SwiftUI

/// Lightweight manual correction surface for validated/generated timing.
/// It never edits lyric text; only millisecond boundaries move, and the result
/// is stored as a corrected manual record for the exact recording/lyrics pair.
struct LyricsTimingEditorView: View {
    let originalRecord: LWTTimingRecord
    let onSave: (LWTTimingRecord) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var record: LWTTimingRecord
    @State private var selectedLineIndex = 0
    @State private var isSaving = false

    init(record: LWTTimingRecord, onSave: @escaping (LWTTimingRecord) async -> Void) {
        self.originalRecord = record
        self.onSave = onSave
        _record = State(initialValue: record)
    }

    private var editableLineIndexes: [Int] {
        record.lines.indices.filter { !record.lines[$0].words.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                summarySection
                linePickerSection
                if editableLineIndexes.contains(selectedLineIndex) {
                    lineAdjustmentSection
                    wordAdjustmentSection
                }
                resetSection
            }
            .navigationTitle("Timing Editor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving…" : "Save") {
                        isSaving = true
                        Task {
                            await onSave(record)
                            isSaving = false
                            dismiss()
                        }
                    }
                    .disabled(isSaving || editableLineIndexes.isEmpty)
                }
            }
        }
    }

    private var summarySection: some View {
        Section {
            LabeledContent("Granularity") {
                Text(record.granularity.rawValue.capitalized)
            }
            LabeledContent("Measured words") {
                Text("\(Int((record.acousticCoverage * 100).rounded()))%")
                    .monospacedDigit()
            }
            LabeledContent("Confidence") {
                Text("\(Int((record.confidence * 100).rounded()))%")
                    .monospacedDigit()
            }
        } header: {
            Text("Timing")
        } footer: {
            Text("Nudge line or word boundaries when recognition lands slightly early or late. Corrections apply only to this recording and lyric version.")
        }
    }

    private var linePickerSection: some View {
        Section("Lines") {
            if editableLineIndexes.isEmpty {
                Text("No editable word timing is stored for this song.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Line", selection: $selectedLineIndex) {
                    ForEach(editableLineIndexes, id: \.self) { index in
                        Text(record.lines[index].originalText)
                            .lineLimit(1)
                            .tag(index)
                    }
                }
                .pickerStyle(.navigationLink)
            }
        }
    }

    private var lineAdjustmentSection: some View {
        Section {
            let line = record.lines[selectedLineIndex]
            LabeledContent("Start") {
                Text(milliseconds(line.startMs))
                    .monospacedDigit()
            }
            LabeledContent("End") {
                Text(milliseconds(line.endMs))
                    .monospacedDigit()
            }
            HStack {
                adjustmentButton("−100 ms", systemImage: "backward.frame") {
                    shiftLine(selectedLineIndex, by: -100)
                }
                adjustmentButton("−25 ms", systemImage: "chevron.backward") {
                    shiftLine(selectedLineIndex, by: -25)
                }
                adjustmentButton("+25 ms", systemImage: "chevron.forward") {
                    shiftLine(selectedLineIndex, by: 25)
                }
                adjustmentButton("+100 ms", systemImage: "forward.frame") {
                    shiftLine(selectedLineIndex, by: 100)
                }
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Whole Line")
        } footer: {
            Text("Moves every measured boundary in the selected line together.")
        }
    }

    private var wordAdjustmentSection: some View {
        Section("Words") {
            ForEach(record.lines[selectedLineIndex].words.indices, id: \.self) { wordIndex in
                let word = record.lines[selectedLineIndex].words[wordIndex]
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(word.originalText)
                            .font(.headline)
                        Spacer()
                        Text("\(milliseconds(word.startMs)) – \(milliseconds(word.endMs))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        adjustmentButton("−50", systemImage: "chevron.backward") {
                            shiftWord(selectedLineIndex, wordIndex, by: -50)
                        }
                        adjustmentButton("+50", systemImage: "chevron.forward") {
                            shiftWord(selectedLineIndex, wordIndex, by: 50)
                        }
                        Spacer()
                        adjustmentButton(" shorter ", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                            adjustWordEnd(selectedLineIndex, wordIndex, by: -40)
                        }
                        adjustmentButton(" longer ", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                            adjustWordEnd(selectedLineIndex, wordIndex, by: 40)
                        }
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(.vertical, 3)
            }
        }
    }

    private var resetSection: some View {
        Section {
            Button(role: .destructive) {
                record = originalRecord
                Haptics.notification(.warning)
            } label: {
                Label("Revert All Unsaved Corrections", systemImage: "arrow.counterclockwise")
            }
        }
    }

    private func adjustmentButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            Haptics.selection()
        } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func shiftLine(_ lineIndex: Int, by deltaMs: Int64) {
        guard record.lines.indices.contains(lineIndex) else { return }
        shiftValue(&record.lines[lineIndex].startMs, by: deltaMs)
        shiftValue(&record.lines[lineIndex].endMs, by: deltaMs)
        for wordIndex in record.lines[lineIndex].words.indices {
            shiftValue(&record.lines[lineIndex].words[wordIndex].startMs, by: deltaMs)
            shiftValue(&record.lines[lineIndex].words[wordIndex].endMs, by: deltaMs)
        }
    }

    private func shiftWord(_ lineIndex: Int, _ wordIndex: Int, by deltaMs: Int64) {
        guard record.lines.indices.contains(lineIndex),
              record.lines[lineIndex].words.indices.contains(wordIndex) else { return }
        let original = record.lines[lineIndex].words[wordIndex]
        shiftValue(&record.lines[lineIndex].words[wordIndex].startMs, by: deltaMs)
        shiftValue(&record.lines[lineIndex].words[wordIndex].endMs, by: deltaMs)

        // Intentional overlapping vocals are valid; only the order of word
        // starts must remain monotonic inside a line.
        if wordIndex > 0 {
            let previousStart = record.lines[lineIndex].words[wordIndex - 1].startMs
            if record.lines[lineIndex].words[wordIndex].startMs < previousStart {
                record.lines[lineIndex].words[wordIndex] = original
                return
            }
        }
        if wordIndex + 1 < record.lines[lineIndex].words.count {
            let nextStart = record.lines[lineIndex].words[wordIndex + 1].startMs
            if record.lines[lineIndex].words[wordIndex].startMs > nextStart {
                record.lines[lineIndex].words[wordIndex] = original
            }
        }
    }

    private func adjustWordEnd(_ lineIndex: Int, _ wordIndex: Int, by deltaMs: Int64) {
        guard record.lines.indices.contains(lineIndex),
              record.lines[lineIndex].words.indices.contains(wordIndex) else { return }
        let start = record.lines[lineIndex].words[wordIndex].startMs
        var end = record.lines[lineIndex].words[wordIndex].endMs + deltaMs
        end = max(start + 25, end)
        if record.durationMs > 0 { end = min(end, record.durationMs) }
        record.lines[lineIndex].words[wordIndex].endMs = end
        if let currentEnd = record.lines[lineIndex].endMs {
            record.lines[lineIndex].endMs = max(currentEnd, end)
        }
    }

    private func shiftValue(_ value: inout Int64?, by deltaMs: Int64) {
        guard let current = value else { return }
        value = max(0, current + deltaMs)
    }

    private func shiftValue(_ value: inout Int64, by deltaMs: Int64) {
        value = max(0, value + deltaMs)
    }

    private func milliseconds(_ value: Int64?) -> String {
        guard let value else { return "—" }
        return milliseconds(value)
    }

    private func milliseconds(_ value: Int64) -> String {
        let seconds = Double(value) / 1000
        return String(format: "%.3f s", seconds)
    }
}
