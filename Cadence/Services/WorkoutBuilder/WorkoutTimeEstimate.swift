import Foundation

/// About how long a workout takes: the generator fits workouts to the minutes asked for with it, and the builder shows
/// it ("≈ 32 min"). Cadence defaults, not measurements — the catalog's seconds per rep plus 5 s to change moves, 45 s
/// a max set, a minute a max hold, and a default pace for each effort on distance steps until the pace curve
/// can say better.
enum WorkoutTimeEstimate {
    static let changeSeconds = 5

    static func seconds(_ spec: WorkoutSpec) -> Int {
        seconds(spec.blocks)
    }

    static func seconds(_ blocks: [WorkoutBlock]) -> Int {
        blocks.reduce(0) { $0 + seconds($1) }
    }

    static func seconds(_ block: WorkoutBlock) -> Int {
        switch block {
        case .steps(let steps): return seconds(steps)
        case .repeatRounds(let rounds, let blocks): return rounds * seconds(blocks)
        case .amrap(let cap, _): return cap
        case .emom(let every, let rounds, _): return every * rounds
        case .forTime(let rounds, let cap, let steps): return min(cap ?? .max, rounds * seconds(steps))
        case .ladder(_, let start, let step, let end, let rest, let id):
            return ladderSeconds(start: start, step: step, end: end ?? start + 7 * step, rest: rest, id: id)
        case .maxSets(_, let sets, let rest, _): return sets * 45 + (sets - 1) * rest
        case .setsUntilMissed(_, let reps, let rest, let id): return 6 * (reps * perRep(id) + rest)
        }
    }

    static func seconds(_ steps: [WorkoutStep]) -> Int {
        steps.reduce(0) { $0 + seconds($1) }
    }

    static func seconds(_ step: WorkoutStep) -> Int {
        switch step.target {
        case .seconds(let n): return n
        case .reps(let n): return n * perRep(step.exerciseID) + changeSeconds
        case .meters(let m): return m * paceSecondsPerKm(step.intensity) / 1000
        case .maxReps: return 45
        case .maxHold, .open: return 60
        }
    }

    /// Default pace, seconds per km, by effort: 7:00/km at effort 2 or less down to 4:15/km at 9 and up.
    static func paceSecondsPerKm(_ intensity: WorkoutIntensity?) -> Int {
        guard case .effort(let effort)? = intensity else { return 360 }
        let byEffort = [420, 420, 420, 390, 360, 330, 300, 285, 270, 255, 255]
        return byEffort[min(10, max(0, effort))]
    }

    /// Every rung's reps, plus the rest after each rung but the last.
    private static func ladderSeconds(start: Int, step: Int, end: Int, rest: WorkoutRestRule, id: String?) -> Int {
        let rungs = Array(stride(from: start, through: max(start, end), by: max(1, step)))
        let rests = rungs.dropLast().reduce(0) { $0 + rest.seconds(afterReps: $1) }
        return rungs.reduce(0, +) * perRep(id) + rests + changeSeconds * rungs.count
    }

    private static func perRep(_ id: String?) -> Int {
        ExerciseCatalog.exercise(id)?.secondsPerRep ?? 3
    }
}
