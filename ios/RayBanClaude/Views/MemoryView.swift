import SwiftUI
import UIKit

/// View and manage memory: delete entries, add your own, import from the Claude app.
struct MemoryView: View {
    @ObservedObject var memory: MemoryStore
    @Binding var enabled: Bool

    @State private var newFact = ""
    @State private var showImport = false
    @State private var confirmClear = false

    var body: some View {
        List {
            Group {
                Section {
                    Toggle("Claude запоминает важное о вас", isOn: $enabled)
                } footer: {
                    Text("Скажите, например: «Эй, Клод, запомни, что я не ем орехи». «Забудь про …» удаляет запись. Список хранится на iPhone, копия – на вашем ПК.")
                }

                if enabled {
                    Section {
                        Button {
                            showImport = true
                        } label: {
                            Label("Перенести из приложения Claude", systemImage: "square.and.arrow.down.on.square")
                        }
                        HStack {
                            TextField("Добавить, например: «Пьёт кофе без сахара»", text: $newFact)
                                .submitLabel(.done)
                                .onSubmit(addFact)
                            Button("Запомнить", action: addFact)
                                .disabled(MemoryStore.clean(newFact).isEmpty)
                        }
                    }

                    Section {
                        if memory.items.isEmpty {
                            Text("Пока ничего не запомнено.").foregroundStyle(Color.hudMuted)
                        }
                        ForEach(memory.items.reversed()) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.text)
                                Text(item.created, format: .dateTime.day().month().year())
                                    .font(.hudMono(10)).foregroundStyle(Color.hudMuted)
                            }
                        }
                        .onDelete { offsets in
                            // Display is reversed (newest on top) → convert indices back
                            let count = memory.items.count
                            memory.remove(at: IndexSet(offsets.map { count - 1 - $0 }))
                        }
                    } header: {
                        HUDLabel("Записей: \(memory.items.count)")
                    } footer: {
                        Text("Смахните влево, чтобы удалить.")
                    }

                    if !memory.items.isEmpty {
                        Section {
                            Button("Забыть всё", role: .destructive) { confirmClear = true }
                        }
                    }
                }
            }
            .hudSection()
        }
        .navigationTitle("Память")
        .hudList()
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showImport) { MemoryImportView(memory: memory) }
        .confirmationDialog("Удалить все записи (\(memory.items.count))?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Забыть всё", role: .destructive) { memory.clear() }
        }
    }

    private func addFact() {
        guard memory.add(newFact) != nil else { return }
        newFact = ""
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// Import from the official Claude app: there you ask Claude for a summary
/// and paste it here. (There is no interface for reading the chats directly.)
struct MemoryImportView: View {
    @ObservedObject var memory: MemoryStore
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var copied = false

    static let prompt = "Кратко перечисли, что ты знаешь обо мне из наших прошлых чатов: имена, семья, работа, предпочтения, планы. Одна строка на пункт, без вступления."

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    step(1, "Откройте приложение Claude и отправьте этот вопрос:")
                    Text(Self.prompt)
                        .font(.callout)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.hudBackground.opacity(0.7), in: RoundedRectangle(cornerRadius: HUDMetrics.radius))
                        .overlay(RoundedRectangle(cornerRadius: HUDMetrics.radius)
                            .strokeBorder(Color.hudLineStrong, lineWidth: HUDMetrics.hairline))
                    Button {
                        UIPasteboard.general.string = Self.prompt
                        copied = true
                    } label: {
                        Label(copied ? "Скопировано ✓" : "Скопировать вопрос", systemImage: "doc.on.doc")
                    }
                    step(2, "Скопируйте ответ Claude и вставьте ниже.")
                } header: {
                    HUDLabel("Как это работает")
                } footer: {
                    Text("Вставляйте только то, что Claude действительно нужно знать.")
                }
                .hudSection()

                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 160)
                        .scrollContentBackground(.hidden)
                    // PasteButton pastes without the "Allow Paste?" prompt
                    PasteButton(payloadType: String.self) { strings in
                        if let pasted = strings.first { text = pasted }
                    }
                } header: {
                    HUDLabel("Ответ Claude")
                } footer: {
                    Text("Каждая строка станет записью. Лишнее удалите.")
                }
                .hudSection()
            }
            .hudList()
            .navigationTitle("Из приложения Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Перенести") {
                        _ = memory.importLines(text)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            HUDStepBadge(number: number)
            Text(text)
        }
    }
}
