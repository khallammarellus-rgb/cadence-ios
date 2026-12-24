import HealthKit

/// What Apple Health logs a run as.
extension RunConfiguration {
    /// A HIIT-mode workout is logged as its main style; plain rounds have none and stay HIIT. Every other mode is a run.
    var healthActivityType: HKWorkoutActivityType {
        switch mode {
        case .hiit: return executorSpec?.mainStyle.healthActivityType ?? .highIntensityIntervalTraining
        case .distance, .time, .lap, .fartlek: return .running
        }
    }
}

extension WorkoutMainStyle {
    var healthActivityType: HKWorkoutActivityType {
        switch self {
        case .running: return .running
        case .hiit: return .highIntensityIntervalTraining
        case .strength: return .functionalStrengthTraining
        }
    }
}
