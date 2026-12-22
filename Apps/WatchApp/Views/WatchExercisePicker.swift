import SwiftUI
import DesignSystem
import DomainModels

/// Exercises in this workout first, then the built-in catalogue by main muscle.
struct WatchExercisePicker: View {
    @Environment(WatchWorkoutController.self) private var controller
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let session = controller.session, !session.exercises.isEmpty {
                    Section("This workout") {
                        ForEach(session.exercises) { exercise in
                            Button(controller.name(exercise.performedExerciseId)) {
                                controller.select(workoutExercise: exercise.id)
                                dismiss()
                            }
                        }
                    }
                }
                let planned = controller.remainingSlots
                if !planned.isEmpty {
                    Section("Planned") {
                        ForEach(planned) { slot in
                            ForEach(slot.candidateExerciseIds, id: \.self) { exerciseId in
                                if let exercise = controller.exercisesById[exerciseId] {
                                    Button {
                                        controller.choose(exercise: exercise, slot: slot)
                                        dismiss()
                                    } label: {
                                        VStack(alignment: .leading) {
                                            Text(exercise.displayName)
                                            if exerciseId != slot.exerciseId {
                                                Text("Instead of \(controller.name(slot.exerciseId))")
                                                    .font(DSFont.caption)
                                                    .foregroundStyle(DSColor.secondaryText)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                ForEach(groups, id: \.muscle) { group in
                    NavigationLink(group.muscle.displayName) {
                        List(group.exercises) { exercise in
                            Button(exercise.displayName) {
                                controller.choose(exercise: exercise)
                                dismiss()
                            }
                        }
                        .navigationTitle(group.muscle.displayName)
                    }
                }
            }
            .navigationTitle("Exercise")
        }
    }

    private var groups: [(muscle: MuscleGroup, exercises: [Exercise])] {
        let grouped = Dictionary(grouping: controller.catalog.filter { !$0.primaryMuscles.isEmpty }) { $0.primaryMuscles[0] }
        return MuscleGroup.allCases.compactMap { muscle in grouped[muscle].map { (muscle, $0) } }
    }
}
