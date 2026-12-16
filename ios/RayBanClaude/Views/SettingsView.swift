import SwiftUI

struct SettingsView: View {
    @ObservedObject var viewModel: SessionViewModel
    @ObservedObject var rayBanManager: RayBanManager
    @ObservedObject var modeManager: ModeManager
    @Environment(\.dismiss) private var dismiss

    @State private var portText = ""
    @State private var testResult: (ok: Bool, text: String)?
    @State private var isTesting = false
    @State private var showRayBanInstructions = false
    @State private var showAddCustomMode = false

    private let accent = Color.hudCyan

    var body: some View {
        NavigationStack {
            List {
                Group {
                    connectionSection
                    directSection
                    memorySection
                    modesSection
                    cameraSection
                    rayBanSection
                    voiceSection
                    aboutSection
                }
                .hudSection()
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Настройки")
            .hudList()
            .sheet(isPresented: $showRayBanInstructions) { RayBanInstructionsView() }
            .sheet(isPresented: $showAddCustomMode) { AddCustomModeView(modeManager: modeManager) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Готово") { dismiss() }.fontWeight(.semibold)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(viewModel.isConnected ? "Подключить заново" : "Подключиться") {
                        Task { await viewModel.connect() }
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear { portText = String(viewModel.config.gatewayPort) }
        }
    }

    // MARK: - Connection

    private var connectionSection: some View {
        Section {
            HStack(spacing: 14) {
                let statusColor = viewModel.isConnected ? Color.hudOK : Color.hudBad
                Image(systemName: viewModel.isConnected ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(statusColor)
                    .hudGlow(statusColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.isConnected ? "Подключено" : "Нет связи")
                        .font(.hudDisplay(15))
                        .textCase(.uppercase)
                        .foregroundStyle(Color.hudInk)
                    Text(connectionDetail)
                        .font(.caption).foregroundStyle(Color.hudMuted)
                }
            }
            .padding(.vertical, 4)

            Picker("Способ связи", selection: $viewModel.config.connectionMode) {
                ForEach(ConnectionMode.allCases.filter { $0 != .gateway }) { Text($0.label).tag($0) }
            }

            if viewModel.config.connectionMode.usesPC {
                LabeledContent("Адрес ПК") {
                    TextField("192.168.178.20", text: $viewModel.config.gatewayHost)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                LabeledContent("Вне дома (Tailscale)") {
                    TextField("100.x.y.z – необязательно", text: $viewModel.config.remoteHost)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                }
                LabeledContent("Порт") {
                    // Separate text state: the field used to jump straight back to 18790 when deleting
                    TextField("18790", text: $portText)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.numberPad)
                        .onChange(of: portText) { _, text in
                            if let port = Int(text), (1024...65535).contains(port) { viewModel.config.gatewayPort = port }
                        }
                }
                LabeledContent("Токен") {
                    SecureField("с панели на ПК", text: $viewModel.config.channelToken)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Button {
                    testConnection()
                } label: {
                    HStack {
                        Label("Проверить связь", systemImage: "bolt.horizontal.circle")
                        Spacer()
                        if isTesting {
                            ProgressView()
                        } else if let testResult {
                            Text(testResult.text).font(.caption).foregroundStyle(testResult.ok ? Color.hudOK : Color.hudBad)
                        }
                    }
                }
            }
        } header: {
            HUDLabel("Связь")
        } footer: {
            Text(connectionFooter)
        }
    }

    private var connectionDetail: String {
        guard viewModel.isConnected else { return "Отсканируйте QR-код или введите данные" }
        return viewModel.viaTailscale ? "Вне дома через Tailscale – по подписке Claude" : "ПК доступен, токен верный"
    }

    private var connectionFooter: String {
        switch viewModel.config.connectionMode {
        case .channel:
            return "Проще всего: запустите start.cmd на ПК и отсканируйте QR-код камерой iPhone. Работает по подписке Claude. Для связи вне дома установите Tailscale на ПК и iPhone и отсканируйте код ещё раз."
        case .gateway:
            return "Этот режим не входит в эту версию."
        case .direct:
            return "Без ПК: iPhone спрашивает Claude напрямую. Нужен платный API-ключ, см. ниже."
        }
    }

    // MARK: - No PC

    private var directSection: some View {
        Section {
            LabeledContent("API-ключ") {
                SecureField("sk-ant-…", text: $viewModel.config.anthropicAPIKey)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            if !viewModel.config.anthropicAPIKey.isEmpty && !viewModel.config.hasDirectKey {
                Label("Не похоже на ключ Anthropic (начинается с sk-ant-)", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.hudWarn)
            }
            Picker("Модель", selection: $viewModel.config.directModel) {
                ForEach(DirectClaudeClient.models) { model in
                    VStack(alignment: .leading) {
                        Text(model.name)
                        Text(model.hint).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(model.id)
                }
            }
            if viewModel.config.connectionMode.usesPC {
                Toggle("Сам, если ПК недоступен", isOn: $viewModel.config.directFallback)
            }
            Toggle("Поиск в интернете", isOn: $viewModel.config.webSearchEnabled)
            if let url = URL(string: "https://console.anthropic.com/settings/keys") {
                Link(destination: url) { Label("Создать ключ на сайте Anthropic", systemImage: "key") }
            }
        } header: {
            HUDLabel("Без ПК (необязательно)")
        } footer: {
            Text("Если у вас подписка Claude, оставьте это пустым. С ключом каждый вопрос оплачивается отдельно, подписка здесь не действует. Ключ хранится только в защищённом хранилище iPhone.")
        }
    }

    // MARK: - Memory

    private var memorySection: some View {
        Section {
            NavigationLink {
                MemoryView(memory: viewModel.memory, enabled: $viewModel.config.memoryEnabled)
            } label: {
                LabeledContent {
                    Text(viewModel.config.memoryEnabled ? "Записей: \(viewModel.memory.items.count)" : "off")
                } label: {
                    Label("Что Claude знает о вас", systemImage: "brain.head.profile")
                }
            }
        } header: {
            HUDLabel("Память")
        } footer: {
            Text("Скажите «Эй, Клод, запомни …». Список хранится на iPhone, копия – на вашем ПК.")
        }
    }

    // MARK: - Modes

    private var modesSection: some View {
        Section {
            ForEach(VisionMode.builtInModes) { mode in
                Toggle(isOn: Binding(
                    get: { modeManager.isBuiltInModeVisible(mode.id) },
                    set: { _ in modeManager.toggleBuiltInModeVisibility(id: mode.id) }
                )) {
                    Label { Text(mode.name) } icon: { Image(systemName: mode.icon).foregroundStyle(mode.swiftColor) }
                }
                .disabled(mode.id == VisionMode.general.id)
            }
            ForEach(modeManager.customModes) { mode in
                Label { Text(mode.name) } icon: { Image(systemName: mode.icon).foregroundStyle(mode.swiftColor) }
            }
            .onDelete { indexSet in
                let modes = modeManager.customModes
                indexSet.map { modes[$0].id }.forEach { modeManager.deleteCustomMode(id: $0) }
            }
            Button {
                showAddCustomMode = true
            } label: {
                Label("Создать свой режим", systemImage: "plus.circle.fill")
            }
        } header: {
            HUDLabel("Режимы")
        } footer: {
            Text("Режим задаёт, как Claude отвечает. Сейчас: \(modeManager.activeMode.name). Свой режим удаляется смахиванием влево.")
        }
    }

    // MARK: - Camera

    private var cameraSection: some View {
        Section {
            Picker("Камера", selection: $viewModel.activeFrameSource) {
                ForEach(FrameSourceType.allCases) { Label($0.rawValue, systemImage: $0.icon).tag($0) }
            }
            .pickerStyle(.segmented)

            LabeledContent("Состояние", value: viewModel.frameSourceStatus.label)

            Toggle("Кадр к каждому вопросу", isOn: $viewModel.config.alwaysSendFrame)

            VStack(alignment: .leading) {
                LabeledContent("Обновлять кадр каждые", value: String(format: "%.1f с", viewModel.config.videoFrameInterval))
                Slider(value: $viewModel.config.videoFrameInterval, in: 0.5...5.0, step: 0.5)
            }
            VStack(alignment: .leading) {
                LabeledContent("Качество картинки", value: "\(Int(viewModel.config.videoJPEGQuality * 100)) %")
                Slider(value: $viewModel.config.videoJPEGQuality, in: 0.3...1.0, step: 0.05)
            }
        } header: {
            HUDLabel("Камера")
        } footer: {
            Text("Claude получает кадр вместе с вопросом, а не видео без остановки. На вопрос о движении («Что происходит?») камера iPhone отправляет сразу четыре последних кадра.")
        }
    }

    // MARK: - Glasses

    private var rayBanSection: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: "eyeglasses").font(.system(size: 22)).foregroundStyle(accent).hudGlow(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(rayBanManager.deviceModel ?? rayBanManager.glassesName).font(.body)
                    if rayBanManager.deviceModel != nil {
                        Text(rayBanManager.glassesName).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let battery = rayBanManager.batteryLevel {
                    Label("\(battery) %", systemImage: batteryIcon(battery)).font(.caption)
                }
            }
            LabeledContent("Регистрация", value: rayBanManager.registrationLabel)
            LabeledContent("Микрофон и голос", value: AudioSessionManager.shared.currentRouteLabel)
            if let open = rayBanManager.hingesOpen {
                LabeledContent("Дужки", value: open ? "open" : "closed")
            }
            if let hint = rayBanManager.updateHint {
                Label(hint, systemImage: "arrow.down.circle").font(.caption).foregroundStyle(Color.hudWarn)
            }
            Toggle("Отвечать без «Эй, Клод»", isOn: $viewModel.config.answerWithoutWakeWord)
            Toggle("Выключать камеру на время ответа", isOn: $viewModel.config.stopCameraForAnswer)
            Text("Включите, если при работающей камере не слышно голоса в очках.").font(.caption).foregroundStyle(.secondary)
            LabeledContent("Смотрим вместе: не чаще", value: String(format: "%.0f с", viewModel.config.lookInterval))
            Slider(value: $viewModel.config.lookInterval, in: 5...60, step: 5)
            Text("Кадр уходит Claude, только если картинка изменилась. Чем чаще, тем быстрее тратится лимит подписки.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Жесты (пробная функция)", isOn: $viewModel.config.glassesGestures)
            if viewModel.config.glassesGestures, rayBanManager.isRegistered {
                LabeledContent("Жесты", value: rayBanManager.gesturesActive ? "active" : "не активны")
                if let hint = rayBanManager.gestureHint {
                    Label(hint, systemImage: "hand.tap").font(.caption).foregroundStyle(Color.hudWarn)
                }
            }
            if rayBanManager.isRegistered {
                Button("Отключить очки", role: .destructive) {
                    Task { await rayBanManager.unregister() }
                }
            } else {
                Button {
                    Task { await viewModel.connectGlasses() }
                } label: {
                    Label("Подключить очки через Meta AI", systemImage: "link.circle.fill")
                }
            }
            Button {
                showRayBanInstructions = true
            } label: {
                Label("Инструкция для Ray-Ban Meta Gen 2", systemImage: "book.closed.fill")
            }
        } header: {
            HUDLabel("Ray-Ban Meta")
        } footer: {
            Text("Очки подключаются один раз, подтверждение откроется в Meta AI. Потом главными будут камера, микрофон и звук очков. Камера очков включается на время вопроса. Жесты – пробная функция: двойное касание – слушать, короткое нажатие кнопки – «Что ты видишь?».")
        }
    }

    private func batteryIcon(_ level: Int) -> String {
        switch level {
        case ..<15: return "battery.0percent"
        case ..<40: return "battery.25percent"
        case ..<65: return "battery.50percent"
        case ..<90: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    // MARK: - Language

    private var voiceSection: some View {
        Section {
            Picker("Язык", selection: $viewModel.config.speechLanguage) {
                ForEach(ClaudeConfig.supportedLanguages, id: \.code) { Text($0.name).tag($0.code) }
            }
            VStack(alignment: .leading) {
                LabeledContent("Отправлять после паузы", value: String(format: "%.1f с", viewModel.config.speechPauseThreshold))
                Slider(value: $viewModel.config.speechPauseThreshold, in: 0.5...3.0, step: 0.25)
            }
            Toggle("Отзываться на «Эй, Клод» и «Джарвис»", isOn: $viewModel.config.wakeWordEnabled)
            Toggle("Слушать дальше после ответа", isOn: $viewModel.config.autoListen)
            Toggle("Слушать, когда iPhone заблокирован", isOn: $viewModel.config.listenWhenLocked)
            Toggle("Не гасить экран", isOn: $viewModel.config.keepScreenOn)

            if viewModel.config.connectionMode != .channel {
                LabeledContent("Ключ ElevenLabs") {
                    SecureField("optional", text: $viewModel.config.elevenLabsAPIKey)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if !viewModel.config.elevenLabsAPIKey.isEmpty {
                    Picker("Голос", selection: $viewModel.config.elevenLabsVoiceId) {
                        ForEach(ElevenLabsVoice.allVoices) { Text("\($0.name) – \($0.description)").tag($0.id) }
                    }
                }
            }
        } header: {
            HUDLabel("Язык и голос")
        } footer: {
            Text((viewModel.config.wakeWordEnabled
                  ? "Скажите «Эй, Клод» или «Джарвис» и сразу вопрос. Чтобы перевести речь другого человека, скажите «Послушай по-английски». Если iPhone не умеет распознавать язык сам, речь обрабатывают серверы Apple. "
                  : "")
                 + (viewModel.config.connectionMode == .channel
                 ? "Говорит бесплатный голос iPhone. Чтобы он звучал естественнее, загрузите улучшенный русский голос: Настройки → Универсальный доступ → Устный контент → Голоса."
                 : "Без ключа ElevenLabs говорит голос iPhone."))
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        Section {
            LabeledContent("Версия", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–") (build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"))")
            if let url = URL(string: "https://github.com/diegohosilver/RayBanClaude") {
                Link(destination: url) { Label("Исходный проект на GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
            }
        } header: {
            HUDLabel("О приложении")
        } footer: {
            Text("Открытый код (MIT), на основе RayBanClaude и VisionClaude. Неофициальный проект, не связан с Meta, Ray-Ban/EssilorLuxottica и Anthropic.")
        }
    }

    private func testConnection() {
        isTesting = true
        testResult = nil
        Task {
            do {
                try await viewModel.bridge.checkAuthorized()
                testResult = (true, "Всё работает")
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                testResult = (false, error.localizedDescription)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            isTesting = false
        }
    }
}

// MARK: - Custom mode

struct AddCustomModeView: View {
    @ObservedObject var modeManager: ModeManager
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var selectedIcon = "star.fill"
    @State private var selectedColor = "#E87B35"
    @State private var systemPrompt = ""
    @State private var quickActionsText = ""

    private let iconOptions = [
        "star.fill", "heart.fill", "flame.fill", "leaf.fill", "hammer.fill", "paintbrush.fill", "wrench.fill", "scissors",
        "cart.fill", "bag.fill", "house.fill", "car.fill", "cross.case.fill", "stethoscope", "pill.fill", "book.fill",
        "graduationcap.fill", "music.note", "camera.fill", "fork.knife", "cup.and.saucer.fill", "pawprint.fill",
        "map.fill", "lightbulb.fill",
    ]
    private let colorOptions = [
        "#E87B35", "#EF4444", "#F59E0B", "#EAB308", "#22C55E", "#06B6D4",
        "#3B82F6", "#6366F1", "#A855F7", "#EC4899", "#F43F5E", "#84CC16",
    ]

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section(hud: "Название") {
                        TextField("например: Повар, Садовник, Учитель", text: $name)
                    }
                    Section(hud: "Значок") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 8) {
                            ForEach(iconOptions, id: \.self) { icon in
                                let isSelected = selectedIcon == icon
                                Button { selectedIcon = icon } label: {
                                    Image(systemName: icon)
                                        .frame(width: 34, height: 34)
                                        .foregroundStyle(isSelected ? Color.white : Color.hudInk)
                                        .background(RoundedRectangle(cornerRadius: HUDMetrics.radius)
                                            .fill(isSelected ? (Color(hex: selectedColor) ?? .orange) : Color.hudSurface))
                                        .overlay(RoundedRectangle(cornerRadius: HUDMetrics.radius)
                                            .strokeBorder(isSelected ? Color.clear : Color.hudLine, lineWidth: HUDMetrics.hairline))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Section(hud: "Цвет") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                            ForEach(colorOptions, id: \.self) { hex in
                                Button { selectedColor = hex } label: {
                                    Circle()
                                        .fill(Color(hex: hex) ?? .orange)
                                        .frame(width: 34, height: 34)
                                        .overlay(Circle().strokeBorder(.white, lineWidth: selectedColor == hex ? 3 : 0))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Section {
                        TextEditor(text: $systemPrompt)
                            .frame(minHeight: 110)
                            .scrollContentBackground(.hidden)
                    } header: {
                        HUDLabel("Указания для Claude")
                    } footer: {
                        Text("Например: «Ты повар. Определи продукты и предложи быстрые блюда».")
                    }
                    Section {
                        TextField("Что это?, Как это приготовить?", text: $quickActionsText)
                    } header: {
                        HUDLabel("Быстрые команды через запятую")
                    }
                }
                .hudSection()
            }
            .hudList()
            .navigationTitle("Новый режим")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Сохранить") { save() }
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                                  || systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        let actions = quickActionsText.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        modeManager.addCustomMode(
            name: name.trimmingCharacters(in: .whitespaces),
            icon: selectedIcon,
            color: selectedColor,
            prompt: systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            quickActions: actions
        )
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }
}

// MARK: - Glasses guide

struct RayBanInstructionsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section(hud: "Что нужно") {
                        Text("Ray-Ban Meta (Gen 2 или Gen 1), Oakley Meta или Meta Ray-Ban Display")
                        Text("Приложение Meta AI версии 290 или новее, очки в нём подключены")
                        Text("Прошивка очков V128 или новее – Meta AI сам предложит обновить")
                        linkRow("Открыть Meta AI в App Store", "https://apps.apple.com/app/meta-ai/id1662457680")
                    }
                    Section(hud: "1 · Включить режим разработчика") {
                        step(1, "Meta AI → Настройки → ваши очки → Developer mode → включить")
                        step(2, "Перезапустите очки: держите кнопку 15 секунд, потом коротко нажмите")
                        Text("После обновления очков этот режим может выключиться – включите снова.")
                            .font(.caption).foregroundStyle(Color.hudMuted)
                    }
                    Section(hud: "2 · Подключить в RayBan Claude") {
                        step(3, "Настройки → «Подключить очки через Meta AI»")
                        step(4, "В Meta AI нажмите «Разрешить» – вы вернётесь сюда")
                        step(5, "Справа внизу выберите «Очки» и разрешите камеру")
                    }
                    Section(hud: "Советы для Gen 2") {
                        Text("Держите дужки раскрытыми: со сложенными камера не работает.")
                        Text("Одно касание панели ставит связь на паузу, ещё одно – возобновляет.")
                        Text("С включёнными жестами: двойное касание – Claude слушает, короткое нажатие кнопки – фото и описание.")
                        Text("С жестами громкость на дужке может не меняться – меняйте её на iPhone.")
                        Text("Claude может сам попросить очки сделать чёткое фото, например чтобы прочитать текст.")
                        Text("При заряде ниже 10 % камера очков не включается.")
                    }
                    Section(hud: "Не работает?") {
                        Text("Очки не найдены: включены ли они, раскрыты ли дужки, есть ли связь в Meta AI?")
                        Text("«Устройство недоступно»: выключите и включите очки, затем подключите снова.")
                        linkRow("Документация Meta", "https://wearables.developer.meta.com/docs/develop/")
                    }
                }
                .hudSection()
            }
            .hudList()
            .navigationTitle("Настройка Ray-Ban Meta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Готово") { dismiss() }.fontWeight(.semibold) }
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            HUDStepBadge(number: number)
            Text(text)
        }
    }

    @ViewBuilder
    private func linkRow(_ title: String, _ urlString: String) -> some View {
        if let url = URL(string: urlString) {
            Link(destination: url) { Label(title, systemImage: "arrow.up.right.square") }
        }
    }
}
