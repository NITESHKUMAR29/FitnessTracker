import Testing
@testable import DomainModels

@Suite("Exercise vocabularies")
struct ExerciseVocabularyTests {
    /// Stored strings must match PRD §5.5 / §5.6 exactly.
    @Test func rawValuesMatchPRD() {
        #expect(Set(Modality.allCases.map(\.rawValue)) == ["resistance", "cardio", "conditioning", "calisthenics", "mobility", "recovery", "warmup"])
        #expect(Set(Laterality.allCases.map(\.rawValue)) == ["bilateral", "unilateral", "alternating", "bilateral_or_unilateral", "not_applicable"])
        #expect(Set(TrackingMode.allCases.map(\.rawValue)) == ["repetition", "duration", "distance", "interval", "hold", "manual_only"])
        #expect(Set(LoadSemantics.allCases.map(\.rawValue)) == ["none", "bodyweight", "bodyweight_assisted", "per_implement", "per_hand", "total_external", "per_side", "machine_pin", "resistance_band", "user_defined"])
        #expect(Set(WristObservability.allCases.map(\.rawValue)) == ["high", "medium", "low", "not_reliably_observable"])
        #expect(Set(ExerciseSource.allCases.map(\.rawValue)) == ["builtin", "custom", "imported"])
        #expect(MuscleGroup.allCases.count == 22)
        #expect(MuscleGroup.hipFlexors.rawValue == "hip_flexors")
        // PRD list plus ski_erg.
        #expect(Equipment.allCases.count == 22)
        #expect(Equipment.plateLoadedMachine.rawValue == "plate_loaded_machine")
    }

    @Test func onlyNotReliablyObservableBlocksPrediction() {
        #expect(WristObservability.allCases.filter { !$0.allowsPrediction } == [.notReliablyObservable])
    }

    @Test func labels() {
        #expect(Equipment.stairClimber.displayName == "Stair climber")
        #expect(MuscleGroup.upperBack.displayName == "Upper back")
        #expect(Modality.warmup.displayName == "Warm-up")
    }
}

@Suite("Search text")
struct SearchTextTests {
    @Test func normalize() {
        #expect(SearchText.normalize("  Push-Up ") == "push up")
        #expect(SearchText.normalize("EZ-Bar   Curl!") == "ez bar curl")
        #expect(SearchText.normalize("Café Crème") == "cafe creme")
        #expect(SearchText.normalize("--") == "")
    }

    @Test func indexAddsSpacelessCopy() {
        let index = SearchText.index(name: "Push-Up", aliases: ["Press-up"], equipment: [.bodyweight])
        #expect(index.contains("push up") && index.contains("pushup") && index.contains("pressup"))
    }

    @Test func tokensDropSimplePlurals() {
        #expect(SearchText.tokens("Hammer Curls") == ["hammer", "curl"])
        #expect(SearchText.tokens("press abs dips") == ["press", "abs", "dip"])
    }
}

@Suite("Custom exercise draft")
struct CustomExerciseDraftTests {
    @Test func validDraftHasNoIssues() {
        let draft = CustomExerciseDraft(name: "Sled push", equipment: [.custom], movementPattern: [.locomotion])
        #expect(draft.validate().isEmpty)
    }

    @Test func emptyDraftListsEveryMissingField() {
        #expect(CustomExerciseDraft().validate() == [.missingName, .missingEquipment, .missingMovementPattern])
    }

    @Test func makeExerciseIsDeterministic() {
        let draft = CustomExerciseDraft(name: "X", equipment: [.dumbbell, .band], movementPattern: [.squat, .hinge])
        let exercise = draft.makeExercise(id: "custom_1")
        #expect(exercise.equipment == [.band, .dumbbell])
        #expect(exercise.movementPattern == [.hinge, .squat])
        #expect(exercise.instructions == nil)
        #expect(exercise.displayNameKey == "exercise.custom_1")
    }
}
