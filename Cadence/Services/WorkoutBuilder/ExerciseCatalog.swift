import Foundation

/// The workout builder's exercise catalog: the short ids specs carry, plus each
/// movement's name, family, equipment, impact, easier and harder variants, and a cue.
///
/// Names are the common, generic names of the movements. The cues are Cadence's own words. Nothing here comes from a
/// military-created training program. The generator and Swap walk the catalog in this order, so a new entry
/// changes seeded workouts: add it at the end of its family's list and bump `WorkoutGenerator.version`.
/// Pure Foundation.
struct CatalogExercise: Equatable, Identifiable {
    let id: String
    let name: String
    let family: ExerciseFamily
    let equipment: WorkoutEquipment
    let impact: ExerciseImpact
    /// Reps (or seconds, for holds) one round asks of a regular-level athlete.
    let base: Int
    let measure: ExerciseMeasure
    /// For time estimates only.
    let secondsPerRep: Int
    /// 0 = an easier variant, 1 = standard, 2 = a harder variant: the generator matches it to the level.
    let tier: Int
    let easier: String?
    let harder: String?
    let cue: String

    init(
        _ id: String, _ name: String, _ family: ExerciseFamily, gear: WorkoutEquipment = [],
        impact: ExerciseImpact = .low, base: Int, holds: Bool = false, pace: Int = 2, tier: Int = 1,
        easier: String? = nil, harder: String? = nil, cue: String
    ) {
        self.id = id
        self.name = name
        self.family = family
        equipment = gear
        self.impact = impact
        self.base = base
        measure = holds ? .seconds : .reps
        secondsPerRep = holds ? 1 : pace
        self.tier = tier
        self.easier = easier
        self.harder = harder
        self.cue = cue
    }
}

enum ExerciseFamily: String {
    case push, pull, squat, lunge, hinge, core, plyo, cardio, warmUp, stretch, run
}

/// Low: no flight phase. Moderate: fast, but a foot or hand stays down. High: jumping or running in place.
enum ExerciseImpact: Int {
    case low, moderate, high
}

enum ExerciseMeasure {
    case reps, seconds
}

/// What the athlete has. Bodyweight needs none of it.
struct WorkoutEquipment: OptionSet, Equatable, Codable {
    let rawValue: Int

    static let pullUpBar = WorkoutEquipment(rawValue: 1 << 0)
    /// A bench, box or sturdy chair.
    static let bench = WorkoutEquipment(rawValue: 1 << 1)
    /// Dumbbells or a kettlebell.
    static let weights = WorkoutEquipment(rawValue: 1 << 2)
}

extension CatalogExercise {
    var holds: Bool { measure == .seconds }

    /// Whether the athlete can do it with what they have, and without jumping when they've asked for none.
    func fits(equipment available: WorkoutEquipment, noJumping: Bool) -> Bool {
        available.isSuperset(of: equipment) && !(noJumping && impact == .high)
    }

    /// Good for max sets and ladders: counted reps, no jumping, upper body or core.
    var suitsMaxSets: Bool {
        measure == .reps && impact == .low && (family == .push || family == .pull || family == .core)
    }
}

enum ExerciseCatalog {
    static let all: [CatalogExercise] =
        pushes + pulls + squats + lunges + hinges + cores + plyos + cardio + warmUps + stretches + runs

    private static let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    static func exercise(_ id: String?) -> CatalogExercise? {
        id.flatMap { byID[$0] }
    }

    /// A family's moves the athlete can do, in catalog order.
    static func options(_ family: ExerciseFamily, equipment: WorkoutEquipment, noJumping: Bool) -> [CatalogExercise] {
        all.filter { $0.family == family && $0.fits(equipment: equipment, noJumping: noJumping) }
    }

    // MARK: - Entries

    private static let pushes: [CatalogExercise] = [
        CatalogExercise("pushup", "Push-ups", .push, base: 10, easier: "inclpush", harder: "diampush",
                        cue: "Hands under your shoulders, body in one straight line. Lower until your chest is a fist "
                            + "from the floor, then press away."),
        CatalogExercise("inclpush", "Incline Push-ups", .push, base: 12, tier: 0, harder: "pushup",
                        cue: "Hands on a bench, counter or wall: the higher the hands, the easier it is. Keep your "
                            + "hips in line with your shoulders."),
        CatalogExercise("diampush", "Diamond Push-ups", .push, base: 8, tier: 2, easier: "pushup", harder: "declpush",
                        cue: "Hands together under your chest, thumbs and index fingers touching. Elbows brush your "
                            + "sides on the way down."),
        CatalogExercise("declpush", "Decline Push-ups", .push, gear: .bench, base: 8, tier: 2, easier: "pushup",
                        cue: "Feet up on a bench, hands on the floor. Keep the body straight and lower your chest "
                            + "between your hands."),
        CatalogExercise("hrpush", "Hand-release Push-ups", .push, base: 8, pace: 3, easier: "pushup",
                        cue: "Lower all the way to the floor, lift your hands for a moment, then press back up in "
                            + "one piece."),
        CatalogExercise("pikepush", "Pike Push-ups", .push, base: 8, pace: 3, tier: 2, easier: "pushup",
                        cue: "Hips high in an upside-down V. Bend your elbows to bring the top of your head toward "
                            + "the floor, then press up."),
        CatalogExercise("dips", "Bench Dips", .push, gear: .bench, base: 12,
                        cue: "Hands on the edge of a bench behind you, fingers forward. Bend your elbows straight "
                            + "back to about a right angle."),
        CatalogExercise("dbpress", "Dumbbell Push Press", .push, gear: .weights, base: 10, pace: 3,
                        cue: "Dumbbells at your shoulders. Dip at the knees, then drive them overhead. Lower with "
                            + "control.")
    ]

    private static let pulls: [CatalogExercise] = [
        CatalogExercise("pullup", "Pull-ups", .pull, gear: .pullUpBar, base: 5, pace: 3, easier: "chinup",
                        cue: "Overhand grip a little wider than your shoulders. Start from a dead hang and pull until "
                            + "your chin clears the bar."),
        CatalogExercise("chinup", "Chin-ups", .pull, gear: .pullUpBar, base: 6, pace: 3, easier: "negpull",
                        harder: "pullup",
                        cue: "Underhand grip about shoulder width. Pull your chest toward the bar, then lower all the "
                            + "way down."),
        CatalogExercise("negpull", "Negative Pull-ups", .pull, gear: .pullUpBar, base: 4, pace: 6, tier: 0,
                        easier: "hang",
                        harder: "chinup",
                        cue: "Step up until your chin is over the bar, then lower yourself as slowly as you can, "
                            + "about five seconds."),
        CatalogExercise("hang", "Dead Hang", .pull, gear: .pullUpBar, base: 20, holds: true, tier: 0, harder: "negpull",
                        cue: "Hang with straight arms and pull your shoulders down, away from your ears. Breathe "
                            + "steadily."),
        CatalogExercise("pronesy", "Prone Y-raises", .pull, base: 12, pace: 3, harder: "snowangel",
                        cue: "Lie face down, arms overhead in a Y, thumbs up. Lift your arms and chest a few inches, "
                            + "squeeze, then lower."),
        CatalogExercise("snowangel", "Reverse Snow Angels", .pull, base: 10, pace: 4, easier: "pronesy",
                        cue: "Face down with your arms hovering at your sides. Sweep them overhead and back without "
                            + "touching the floor."),
        CatalogExercise("dbrow", "Dumbbell Rows", .pull, gear: .weights, base: 10, pace: 3, harder: "renegade",
                        cue: "Hinge forward with a flat back, dumbbells hanging. Row them to your ribs, then lower "
                            + "slowly."),
        CatalogExercise("renegade", "Renegade Rows", .pull, gear: .weights, base: 8, pace: 4, tier: 2, easier: "dbrow",
                        cue: "High plank on two dumbbells, feet wide. Row one to your ribs without twisting your "
                            + "hips, then the other.")
    ]

    private static let squats: [CatalogExercise] = [
        CatalogExercise("squat", "Air Squats", .squat, base: 15, easier: "halfsquat", harder: "pausesquat",
                        cue: "Feet about shoulder width. Sit your hips back and down until your thighs are about "
                            + "level, chest up, then stand tall."),
        CatalogExercise("halfsquat", "Half Squats", .squat, base: 15, tier: 0, harder: "squat",
                        cue: "Squat only halfway down, to where you stay in control. Go a little deeper as it gets "
                            + "easier."),
        CatalogExercise("pausesquat", "Pause Squats", .squat, base: 10, pace: 4, tier: 2, easier: "squat",
                        cue: "Squat down and hold the bottom for two seconds before you stand. No bouncing."),
        CatalogExercise("wallsit", "Wall Sit", .squat, base: 40, holds: true,
                        cue: "Back flat against a wall, thighs about level with the floor, knees over your ankles. "
                            + "Hold."),
        CatalogExercise("goblet", "Goblet Squats", .squat, gear: .weights, base: 12, pace: 3, easier: "squat",
                        cue: "Hold one weight at your chest. Sit down between your heels with your elbows inside your "
                            + "knees."),
        CatalogExercise("thruster", "Dumbbell Thrusters", .squat, gear: .weights, base: 10, pace: 3,
                        tier: 2, easier: "goblet",
                        cue: "Squat with dumbbells at your shoulders, then stand and press them overhead in one smooth "
                            + "move.")
    ]

    private static let lunges: [CatalogExercise] = [
        CatalogExercise("revlunge", "Reverse Lunges", .lunge, base: 12, easier: "splitsq", harder: "walklunge",
                        cue: "Step one foot back and lower until both knees bend to about a right angle. Push through "
                            + "the front heel; alternate legs."),
        CatalogExercise("splitsq", "Split Squats", .lunge, base: 10, pace: 3, harder: "revlunge",
                        cue: "Staggered stance. Lower straight down and back up without stepping; switch legs "
                            + "halfway."),
        CatalogExercise("latlunge", "Lateral Lunges", .lunge, base: 10, pace: 3,
                        cue: "Step wide to one side and sit into that hip with the other leg straight. Push back to "
                            + "the middle; alternate."),
        CatalogExercise("walklunge", "Walking Lunges", .lunge, base: 12, easier: "revlunge",
                        cue: "Lunge forward, then bring the back foot through into the next lunge. Keep your torso "
                            + "tall."),
        CatalogExercise("stepup", "Step-ups", .lunge, gear: .bench, base: 12, pace: 3, easier: "revlunge",
                        harder: "bulgarian",
                        cue: "Whole foot on a sturdy bench or box. Drive through that heel to stand tall, step down "
                            + "with control; alternate."),
        CatalogExercise("bulgarian", "Bulgarian Split Squats", .lunge, gear: .bench, base: 10, pace: 4,
                        tier: 2, easier: "splitsq",
                        cue: "Back foot on a bench behind you. Lower until the front thigh is about level; switch legs "
                            + "halfway.")
    ]

    private static let hinges: [CatalogExercise] = [
        CatalogExercise("bridge", "Glute Bridges", .hinge, base: 15, harder: "slbridge",
                        cue: "On your back, knees bent, feet flat. Press through your heels until knees, hips and "
                            + "shoulders line up."),
        CatalogExercise("slbridge", "Single-leg Glute Bridges", .hinge, base: 10, pace: 3, tier: 2, easier: "bridge",
                        cue: "One foot down, the other leg up. Lift your hips without letting them tip; switch legs "
                            + "halfway."),
        CatalogExercise("goodmorn", "Good Mornings", .hinge, base: 15,
                        cue: "Hands behind your head, soft knees. Push your hips back with a flat back until the "
                            + "hamstrings pull, then stand."),
        CatalogExercise("superman", "Superman Hold", .hinge, base: 20, holds: true,
                        cue: "Face down. Lift your arms, chest and legs a few inches off the floor, neck long, and "
                            + "hold."),
        CatalogExercise("slreach", "Single-leg Reaches", .hinge, base: 10, pace: 3,
                        cue: "Balance on one leg and hinge forward, reaching for the floor as the other leg extends "
                            + "behind you. Alternate."),
        CatalogExercise("kbswing", "Kettlebell Swings", .hinge, gear: .weights, impact: .moderate, base: 15,
                        cue: "Hike the bell back between your legs, then snap your hips forward so it floats to chest "
                            + "height. Arms stay loose."),
        CatalogExercise("dbrdl", "Dumbbell Romanian Deadlifts", .hinge, gear: .weights, base: 12, pace: 3,
                        cue: "Soft knees, flat back. Slide the weights down your thighs as your hips go back, then "
                            + "squeeze your glutes to stand.")
    ]

    private static let cores: [CatalogExercise] = [
        CatalogExercise("situp", "Sit-ups", .core, base: 15, easier: "crunch", harder: "vup",
                        cue: "Knees bent, feet flat. Curl up until your chest reaches your thighs, then lower with "
                            + "control. Don't pull on your neck."),
        CatalogExercise("crunch", "Crunches", .core, base: 20, tier: 0, harder: "situp",
                        cue: "Knees bent. Curl your ribs toward your hips until your shoulder blades leave the floor. "
                            + "Small, controlled range."),
        CatalogExercise("vup", "V-ups", .core, base: 10, pace: 3, tier: 2, easier: "situp",
                        cue: "Lie flat, arms overhead. Lift your legs and chest together to reach your shins, then "
                            + "lower slowly."),
        CatalogExercise("revcrunch", "Reverse Crunches", .core, base: 15, harder: "legraise",
                        cue: "On your back with your knees pulled in. Curl your hips off the floor toward your ribs, "
                            + "then lower slowly."),
        CatalogExercise("plank", "Forearm Plank", .core, base: 30, holds: true, easier: "kneeplank",
                        harder: "llplank",
                        cue: "Forearms under your shoulders, one straight line from head to heels. Brace your middle "
                            + "and don't let your hips sag."),
        CatalogExercise("kneeplank", "Kneeling Plank", .core, base: 30, holds: true, tier: 0, harder: "plank",
                        cue: "A forearm plank with your knees down: a straight line from your head to your knees."),
        CatalogExercise("llplank", "Long-lever Plank", .core, base: 20, holds: true, tier: 2, easier: "plank",
                        cue: "A forearm plank with your elbows a few inches ahead of your shoulders. Shorter holds, "
                            + "more work."),
        CatalogExercise("sideplank", "Side Plank", .core, base: 30, holds: true,
                        cue: "On one forearm, feet stacked, hips lifted in a straight line. Switch sides halfway."),
        CatalogExercise("hollow", "Hollow Hold", .core, base: 20, holds: true, tier: 2, easier: "deadbug",
                        cue: "Low back pressed down, arms and legs long and a few inches up. Bend your knees to make "
                            + "it easier."),
        CatalogExercise("deadbug", "Dead Bugs", .core, base: 12, pace: 3, harder: "hollow",
                        cue: "On your back, arms up, knees over hips. Lower the opposite arm and leg slowly while your "
                            + "low back stays down; alternate."),
        CatalogExercise("bicycle", "Bicycle Crunches", .core, base: 20, pace: 1,
                        cue: "Bring an elbow toward the opposite knee as the other leg reaches long. Slow and "
                            + "controlled; alternate."),
        CatalogExercise("flutter", "Flutter Kicks", .core, base: 30, pace: 1,
                        cue: "On your back, hands under your hips, legs straight. Small quick kicks a few inches up, "
                            + "low back down."),
        CatalogExercise("legraise", "Lying Leg Raises", .core, base: 12, pace: 3, easier: "revcrunch",
                        harder: "hangknee",
                        cue: "On your back, legs straight. Raise them to vertical and lower slowly without arching "
                            + "your back."),
        CatalogExercise("hangknee", "Hanging Knee Raises", .core, gear: .pullUpBar, base: 10, pace: 3,
                        easier: "legraise",
                        cue: "Hang from the bar and draw your knees to your chest without swinging. Lower with "
                            + "control."),
        CatalogExercise("shtaps", "Plank Shoulder Taps", .core, base: 20, pace: 1,
                        cue: "High plank, feet wide. Tap each hand to the opposite shoulder without rocking your "
                            + "hips."),
        CatalogExercise("birddog", "Bird Dogs", .core, base: 12, pace: 3,
                        cue: "On hands and knees, reach one arm and the opposite leg long. Pause, return, alternate. "
                            + "Back stays flat."),
        CatalogExercise("russtwist", "Russian Twists", .core, base: 20, pace: 1,
                        cue: "Sit leaning back, feet down or lifted. Turn your shoulders side to side, touching the "
                            + "floor beside each hip.")
    ]

    private static let plyos: [CatalogExercise] = [
        CatalogExercise("jumpsquat", "Jump Squats", .plyo, impact: .high, base: 10, easier: "squat",
                        harder: "tuckjump",
                        cue: "Squat down, then jump straight up. Land softly through the balls of your feet into the "
                            + "next squat."),
        CatalogExercise("splitjump", "Split Jumps", .plyo, impact: .high, base: 12, tier: 2, easier: "revlunge",
                        cue: "From a lunge, jump and switch legs in the air. Land softly with both knees bent."),
        CatalogExercise("skater", "Skater Hops", .plyo, impact: .high, base: 16, pace: 1, easier: "latlunge",
                        cue: "Leap sideways from one foot to the other, landing softly and sweeping the trailing leg "
                            + "behind you."),
        CatalogExercise("tuckjump", "Tuck Jumps", .plyo, impact: .high, base: 8, tier: 2, easier: "jumpsquat",
                        cue: "Jump and drive your knees toward your chest. Land softly and reset before the next one."),
        CatalogExercise("broadjump", "Broad Jumps", .plyo, impact: .high, base: 6, pace: 4, tier: 2,
                        easier: "jumpsquat",
                        cue: "Swing your arms and jump forward as far as you can. Land softly on both feet, then walk "
                            + "back."),
        CatalogExercise("pogo", "Pogo Hops", .plyo, impact: .high, base: 20, pace: 1, easier: "jacks",
                        cue: "Small, quick hops on the balls of your feet with stiff ankles, like a spring.")
    ]

    private static let cardio: [CatalogExercise] = [
        CatalogExercise("burpee", "Burpees", .cardio, impact: .high, base: 8, pace: 4, easier: "stepburpee",
                        cue: "Squat, kick your feet back to a plank, chest to the floor, feet back in, then jump with "
                            + "your hands overhead."),
        CatalogExercise("stepburpee", "Step-back Burpees", .cardio, impact: .moderate, base: 8, pace: 5,
                        tier: 0, harder: "burpee",
                        cue: "Hands down, step back into a plank one foot at a time, step back in, and stand tall. No "
                            + "jump."),
        CatalogExercise("climber", "Mountain Climbers", .cardio, impact: .moderate, base: 20, pace: 1,
                        cue: "High plank. Drive one knee toward your chest, then switch quickly, hips low and level."),
        CatalogExercise("highknees", "High Knees", .cardio, impact: .high, base: 30, pace: 1, easier: "kneemarch",
                        cue: "Run in place, knees to hip height, arms pumping. Stay light on your feet."),
        CatalogExercise("kneemarch", "High-knee March", .cardio, base: 30, pace: 1, tier: 0, harder: "highknees",
                        cue: "March in place, lifting each knee to hip height with a strong arm swing. Quick, but no "
                            + "jump."),
        CatalogExercise("jacks", "Jumping Jacks", .cardio, impact: .high, base: 30, pace: 1, easier: "stepjacks",
                        cue: "Jump your feet wide as your arms swing overhead, then back together. Land softly."),
        CatalogExercise("stepjacks", "Step Jacks", .cardio, base: 30, pace: 1, tier: 0, harder: "jacks",
                        cue: "Step one foot out as your arms go overhead, then back; alternate sides. A jumping jack "
                            + "without the jump."),
        CatalogExercise("bearcrawl", "Bear Crawl", .cardio, impact: .moderate, base: 30, holds: true,
                        cue: "Hands and feet down, knees an inch off the floor. Crawl forward and back with small "
                            + "steps, back flat."),
        CatalogExercise("shadowbox", "Shadow Boxing", .cardio, base: 40, holds: true,
                        cue: "Light on your feet, hands up. Quick straight punches and hooks, turning from your hips.")
    ]

    /// The two ways a calisthenics warm-up opens, then dynamic moves (45 s each in a warm-up).
    private static let warmUps: [CatalogExercise] = [
        CatalogExercise("marchip", "March in Place", .warmUp, base: 60, holds: true,
                        cue: "March in place with an easy arm swing, lifting your knees a little higher as you go."),
        CatalogExercise("jogip", "Jog in Place", .warmUp, impact: .high, base: 60, holds: true,
                        cue: "Easy jog in place on the balls of your feet, shoulders relaxed.")
    ] + timed(.warmUp, [
        ("armcircle", "Arm Circles", "Arms out to the sides. Small circles that grow bigger; switch direction halfway."),
        ("legswing", "Leg Swings",
         "Hold something for balance. Swing one leg forward and back, relaxed; switch legs halfway."),
        ("hipcircle", "Hip Circles", "Hands on hips, feet apart. Big, slow circles with your hips; switch direction halfway."),
        ("inchworm", "Inchworms",
         "Fold forward, walk your hands out to a plank, then walk your feet up to your hands. Stand and repeat."),
        ("wgs", "Lunge with Reach",
         "Step into a lunge, put the same-side hand down, then turn and reach the other arm to the ceiling. Alternate sides."),
        ("kneehug", "Walking Knee Hugs",
         "Step forward and pull one knee to your chest, rising onto the other toes. Alternate."),
        ("sqreach", "Squat to Reach", "Squat down, then stand and reach both arms overhead. Slow and smooth."),
        ("torso", "Torso Twists", "Feet apart, arms loose. Turn your shoulders side to side and let your arms swing.")
    ])

    /// Cool-down stretches, 45 s each.
    private static let stretches = timed(.stretch, [
        ("hamstr", "Hamstring Stretch",
         "Sit with one leg straight and fold gently over it until the back of the leg stretches. Switch halfway."),
        ("quadstr", "Quad Stretch",
         "Standing, hold one foot behind you and bring the heel toward your glutes, knees together. Switch halfway."),
        ("hipflex", "Hip Flexor Stretch",
         "Half-kneeling, tuck your hips under and shift forward until the front of the back hip stretches. Switch halfway."),
        ("chest", "Chest Stretch",
         "Forearm on a wall or doorframe at shoulder height. Turn away until your chest opens. Switch halfway."),
        ("childpose", "Child's Pose",
         "Kneel, sit back on your heels and reach your arms forward along the floor. Breathe slowly."),
        ("calfstr", "Calf Stretch",
         "Hands on a wall, one leg back with the heel down. Lean in until the calf stretches. Switch halfway."),
        ("figure4", "Figure-four Stretch",
         "On your back, cross one ankle over the other knee and pull that leg toward you. Switch halfway.")
    ])

    /// Run steps: the generator sets their time or distance and effort.
    private static let runs = timed(.run, [
        ("jog", "Easy Jog", "Conversational: you could talk in full sentences."),
        ("walk", "Walk", "Easy walking. Let your breathing settle."),
        ("stride", "Strides",
         "Build over 20 seconds to fast but relaxed, near top speed without straining. Tall posture, quick light steps."),
        ("fast", "Fast", "Hard but controlled: a pace you could hold for a few minutes, not longer."),
        ("tempo", "Tempo", "Comfortably hard: a pace you could hold for about an hour. Short phrases only."),
        ("hill", "Hill", "Uphill and hard: shorter steps, drive your knees and arms, stay tall. Easy jog or walk back down."),
        ("run", "Run", "Strong, steady running between the moves. Save something for the reps."),
        ("recjog", "Recovery Jog", "Very easy, so your breathing comes back down before the next rep."),
        ("cooljog", "Cool-down Jog", "Very easy jogging or walking to bring your heart rate down."),
        ("easyrun", "Easy Run", "Easy the whole way: you could hold a conversation. Slow down on hills.")
    ])

    /// Timed moves with no equipment and no jumping, from (id, name, cue).
    private static func timed(_ family: ExerciseFamily, _ entries: [(String, String, String)]) -> [CatalogExercise] {
        entries.map { CatalogExercise($0.0, $0.1, family, base: 45, holds: true, cue: $0.2) }
    }
}
