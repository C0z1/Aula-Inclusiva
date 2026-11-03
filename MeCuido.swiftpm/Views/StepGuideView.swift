import SwiftUI

/// Pantalla 3: Guía visual en acción. Acompaña al niño mientras hace la actividad
/// en el mundo real; la app muestra el "cómo", pero la acción la hace él.
struct StepGuideView: View {
    let routine: Routine
    let onExit: () -> Void
    private let startIndex: Int

    static let doItYourself = "¡Ahora hazlo tú y presiona el botón cuando termines!"

    init(routine: Routine, startIndex: Int, onExit: @escaping () -> Void) {
        self.routine = routine
        self.onExit = onExit
        self.startIndex = min(max(startIndex, 0), max(routine.steps.count - 1, 0))
    }

    var body: some View {
        // Una rutina sin pasos (posible con rutinas editables) no debe tronar la guía.
        if routine.steps.isEmpty {
            EmptyRoutineView(onExit: onExit)
                .navigationTitle(routine.title)
                .navigationBarTitleDisplayMode(.inline)
        } else {
            StepGuideContent(routine: routine, startIndex: startIndex, onExit: onExit)
        }
    }
}

/// Guía de una rutina con al menos un paso.
private struct StepGuideContent: View {
    let routine: Routine
    let onExit: () -> Void

    @Environment(ProgressStore.self) private var progress
    @Environment(SettingsStore.self) private var settings
    @Environment(RoutineStore.self) private var routines
    @Environment(MediaStore.self) private var media
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var index: Int
    /// Revisión final antes de celebrar (si el adulto la activó en el plan).
    @State private var showReview = false
    @State private var timer = StepTimer()
    @State private var started = false
    @State private var doneCount = 0
    @State private var showSuccess = false
    @State private var successTask: Task<Void, Never>?
    @State private var showCelebration = false
    @State private var newAccessory: Accessory?
    @State private var newStickers: [Achievement] = []
    /// Estampas que ya tenía al abrir la guía: las de pasos se ganan antes de terminar la rutina.
    @State private var earnedAtStart: Set<String> = []
    /// Un doble toque o un temblor no debe marcar el paso siguiente sin haberlo hecho.
    @State private var doneTaps = RepeatTapFilter()
    /// Última frase de ánimo, para no repetirla seguida.
    @State private var cheer: String?
    /// Frase de calma cuando el temporizador llega a cero.
    @State private var patience: String?

    private let speech = SpeechService.shared

    init(routine: Routine, startIndex: Int, onExit: @escaping () -> Void) {
        self.routine = routine
        self.onExit = onExit
        _index = State(initialValue: startIndex)
    }

    private var step: RoutineStep { routine.steps[index] }

    private var guide: some View {
        ScrollView {
            VStack(spacing: Theme.spacing) {
                HStack(alignment: .center, spacing: Theme.spacing) {
                    Text("Paso \(index + 1) de \(routine.steps.count)")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    PetBuddy(cheer: showSuccess ? cheer : nil, trigger: doneCount)
                }
                .frame(maxWidth: 700)

                StepPictogram(step: step, size: 260)
                    .id(step.id)
                    .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))

                Text(step.title)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)

                Text(step.instruction)
                    .font(.title2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 600)

                Label(StepGuideView.doItYourself, systemImage: "figure.wave")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Theme.primary)
                    .multilineTextAlignment(.center)

                controls

                if timer.isFinished {
                    Label(patience ?? Encouragement.takeYourTime[0], systemImage: "tortoise.fill")
                        .font(.body.bold())
                        .padding(20)
                        .background(Theme.pause, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                        .transition(.opacity)
                }
            }
            .padding(Theme.padding)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .safeAreaInset(edge: .bottom) {
            Button(action: markDone) {
                Label("¡Hecho!", systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(.primary)
            .padding(.horizontal, Theme.padding)
            .padding(.vertical, 16)
            .background(Theme.background)
            .accessibilityHint("Presiónalo cuando hayas terminado este paso")
        }
        .overlay {
            if showSuccess {
                SuccessBadge()
                    .transition(.opacity)
            }
        }
    }

    var body: some View {
        Group {
            if showReview {
                RoutineReviewView(routine: routine, onConfirm: confirmReview, onRevisit: revisit)
                    .transition(.opacity)
            } else {
                guide
            }
        }
        .navigationTitle(routine.title)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: doneCount)
        .task { await runTimer() }
        .onAppear {
            // El tiempo depende del ritmo elegido en Ajustes, que solo está disponible aquí.
            guard !started else { return }
            started = true
            earnedAtStart = progress.earnedAchievementIDs(for: routines.allRoutines)
            timer.reset(seconds: settings.seconds(for: step))
            if settings.autoNarration { speakStep() }
        }
        .onDisappear {
            speech.stop()
            successTask?.cancel()
        }
        .onChange(of: scenePhase) { _, phase in
            // Si la app pasa a segundo plano, el temporizador se detiene (ver tick) y la voz calla.
            if phase != .active { speech.stop() }
        }
        // Se sale de la guía hasta que la celebración terminó de cerrarse: si la guía se quita
        // mientras la celebración sigue en pantalla, esta pierde sus stores y la app se cierra.
        .fullScreenCover(isPresented: $showCelebration, onDismiss: onExit) {
            CelebrationView(accessory: newAccessory,
                            after: routines.plan(for: routine).afterActivity,
                            newStickers: newStickers) {
                showCelebration = false
            }
            .environment(settings)
            .environment(progress)
        }
    }

    // MARK: - Controles

    /// En horizontal si cabe; con texto grande o pantalla angosta, se apilan.
    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Theme.spacing) {
                VStack(spacing: 16) { listenButton; previousButton }
                timerRing
                VStack(spacing: 16) { pauseButton; moreTimeButton }
            }

            VStack(spacing: Theme.spacing) {
                timerRing
                VStack(spacing: 16) {
                    listenButton
                    pauseButton
                    moreTimeButton
                    previousButton
                }
                .frame(maxWidth: 500)
            }
        }
    }

    private var timerRing: some View {
        TimerRing(remaining: timer.remaining, total: timer.total, isPaused: timer.isPaused)
    }

    private var listenButton: some View {
        Button {
            speakStep()
        } label: {
            Label("Escuchar de nuevo", systemImage: "speaker.wave.2.fill")
        }
        .buttonStyle(.secondary)
    }

    @ViewBuilder
    private var previousButton: some View {
        if index > 0 {
            Button {
                go(to: index - 1)
            } label: {
                Label("Paso anterior", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.secondary)
        }
    }

    private var pauseButton: some View {
        Button {
            timer.isPaused.toggle()
        } label: {
            Label(timer.isPaused ? "Seguir" : "Pausa",
                  systemImage: timer.isPaused ? "play.fill" : "pause.fill")
        }
        .buttonStyle(.secondary)
    }

    private var moreTimeButton: some View {
        Button {
            timer.addTime()
        } label: {
            Label("Más tiempo", systemImage: "plus.circle.fill")
        }
        .buttonStyle(.secondary)
        .accessibilityHint("Agrega \(StepTimer.extraTime) segundos")
    }

    // MARK: - Acciones

    @MainActor
    private func runTimer() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard !showCelebration, !showReview, scenePhase == .active else { continue }
            let wasFinished = timer.isFinished
            withAnimation { timer.tick() }
            if !wasFinished, timer.isFinished { encourageToContinue() }
        }
    }

    /// Al llegar a cero el tiempo no pasa nada malo: solo se le anima a seguir a su ritmo.
    private func encourageToContinue() {
        patience = Encouragement.pick(from: Encouragement.takeYourTime, avoiding: patience)
        // Si sigue la narración (p. ej. la voz de un familiar), no se interrumpe: la frase ya se ve en pantalla.
        if settings.autoNarration, !speech.isNarrating, let patience { settings.speak(patience) }
    }

    private func speakStep(prefix: String = "") {
        // Con voz grabada por un familiar se reproduce tal cual (sin el prefijo).
        settings.narrate("\(prefix)\(step.title). \(step.instruction) \(StepGuideView.doItYourself)",
                         recording: media.existingURL(for: .voice, stepID: step.id))
    }

    private func go(to newIndex: Int, prefix: String = "") {
        withAnimation(reduceMotion ? nil : .spring) {
            index = newIndex
        }
        timer.reset(seconds: settings.seconds(for: step))
        if settings.autoNarration {
            speakStep(prefix: prefix)
        }
    }

    private func markDone() {
        guard !showCelebration, doneTaps.accepts() else { return }
        progress.complete(step)
        doneCount += 1

        if let next = progress.nextPendingIndex(in: routine) {
            settings.play(.stepDone)
            flashSuccess()
            cheer = Encouragement.pick(from: Encouragement.stepDone, avoiding: cheer)
            go(to: next, prefix: "\(cheer ?? "¡Muy bien!") Sigue: ")
        } else if routines.plan(for: routine).reviewEnabled {
            settings.play(.stepDone)
            withAnimation(reduceMotion ? nil : .default) { showReview = true }
            if settings.autoNarration {
                settings.speak(RoutineReviewView.spokenPrompt)
            } else {
                speech.stop()
            }
        } else {
            finishRoutine()
        }
    }

    /// «¡Sí, hice todo!» aparece donde estaba «¡Hecho!»: un doble toque no debe saltarse la revisión.
    private func confirmReview() {
        guard !showCelebration, doneTaps.accepts() else { return }
        finishRoutine()
    }

    private func finishRoutine() {
        speech.stop()
        settings.play(.routineDone)
        newAccessory = progress.finish(routine)
        newStickers = progress.newAchievements(for: routines.allRoutines, since: earnedAtStart)
        showCelebration = true
    }

    /// Desde la revisión, vuelve a un paso para repasarlo. Al presionar «¡Hecho!» se regresa a la revisión.
    private func revisit(_ stepIndex: Int) {
        withAnimation(reduceMotion ? nil : .default) { showReview = false }
        go(to: stepIndex, prefix: "Vamos a repasar: ")
    }

    private func flashSuccess() {
        successTask?.cancel()
        withAnimation { showSuccess = true }
        successTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            withAnimation { showSuccess = false }
        }
    }
}

/// Se muestra si una rutina no tiene pasos todavía.
private struct EmptyRoutineView: View {
    let onExit: () -> Void

    var body: some View {
        VStack(spacing: Theme.padding) {
            Spacer()
            Image(systemName: "square.dashed")
                .font(.system(size: 80))
                .foregroundStyle(Theme.retry)
                .accessibilityHidden(true)
            Text("Esta rutina todavía no tiene pasos")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("Pídele a un adulto que los agregue en los ajustes.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
            Button(action: onExit) {
                Label("Volver al inicio", systemImage: "house.fill")
            }
            .buttonStyle(.primary)
            .frame(maxWidth: 500)
        }
        .padding(Theme.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}

/// La mascota acompaña la guía: salta y dice una frase de ánimo al terminar cada paso.
private struct PetBuddy: View {
    let cheer: String?
    let trigger: Int

    @Environment(ProgressStore.self) private var progress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 12) {
            if let cheer {
                Text(cheer)
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.white, in: Capsule())
                    .overlay(Capsule().stroke(Theme.secondaryButton, lineWidth: 2))
                    .transition(.opacity)
            }
            // Salto con escala: `symbolEffect` no anima las mascotas ilustradas.
            AvatarView(progress: progress, size: 72)
                .phaseAnimator([1.0, 1.15, 1.0], trigger: reduceMotion ? 0 : trigger) { view, scale in
                    view.scaleEffect(scale)
                }
        }
        // La frase ya se dice en voz alta; VoiceOver no necesita repetirla.
        .accessibilityHidden(true)
    }
}

private struct SuccessBadge: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 140))
            .foregroundStyle(.white, Theme.success)
            .padding(40)
            .background(.ultraThinMaterial, in: Circle())
            .accessibilityHidden(true)
    }
}

#Preview {
    NavigationStack {
        StepGuideView(routine: Routine.all[0], startIndex: 0) {}
    }
    .environment(ProgressStore())
    .environment(SettingsStore())
    .environment(RoutineStore())
    .environment(MediaStore())
    .fontDesign(.rounded)
}
