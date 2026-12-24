import Foundation
import OSLog
import SwiftData

/// Local-only demo content for screenshots / marketing builds.
/// Seeds orgs, 20 persona profiles, memberships, activity, distance runs, and MCCS-style HIIT.
enum DemoModeSeeder {
    private static let log = Logger(subsystem: "com.cadence.app", category: "DemoSeed")

    /// Bump to re-seed additive content on next cold start with a fresh flag clear, or delete app.
    private static let seedKey = "cadence.demoMode.v2"
    private static let mileMeters = 1609.34
    /// ~8:30 min/mi baseline for the primary user (leaderboard “you” row).
    static let userDemoPaceSeconds: TimeInterval = 8.5 * 60

    struct LeaderboardPersona: Identifiable {
        let id: UUID
        let name: String
        let username: String
        let distanceMilesWeek: Double
        let paceSecondsPerMile: TimeInterval
    }

    /// 20 demo friends used by the leaderboard when API data is empty.
    private(set) static var leaderboardPersonas: [LeaderboardPersona] = []

    static var isSeeded: Bool {
        UserDefaults.standard.bool(forKey: seedKey)
    }

    static func resetSeedFlag() {
        UserDefaults.standard.removeObject(forKey: seedKey)
        UserDefaults.standard.removeObject(forKey: "cadence.demoMode.v1")
        leaderboardPersonas = []
    }

    @MainActor
    static func seedIfNeeded(context: ModelContext, profile: UserProfile?) {
        #if CADENCE_DELTA
        // Always refresh in-memory persona list for leaderboard.
        if leaderboardPersonas.isEmpty {
            leaderboardPersonas = makePersonas()
        }

        guard !UserDefaults.standard.bool(forKey: seedKey) else {
            // Still ensure personas exist in SwiftData if v1 left orgs without roster.
            if let profile {
                ensureDemoPersonasAndMemberships(context: context, profile: profile)
                try? context.save()
            }
            return
        }
        guard let profile else { return }

        profile.isAccountValidated = true
        profile.hasCompletedOrganizerTutorial = true // skip tutorial during demos
        if profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profile.name = "Demo Runner"
        }
        if profile.username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profile.username = "demo_runner"
        }

        seedOrganizations(context: context, profile: profile)
        ensureDemoPersonasAndMemberships(context: context, profile: profile)
        seedUserRunsAndWorkouts(context: context, profile: profile)
        leaderboardPersonas = makePersonas()
        seedBulletinsChallengesAndActivity(context: context, profile: profile)

        try? context.save()
        UserDefaults.standard.set(true, forKey: seedKey)
        UserDefaults.standard.set(true, forKey: "cadence.demoPaceRunsSeeded")
        UserDefaults.standard.set(true, forKey: "semperRun.demoPaceRunsSeeded") // legacy read-compat
        UserDefaults.standard.set(true, forKey: "cadence.demoMode.v1")
        Self.log.info("v2 seeded orgs, 20 personas, activity, runs, HIIT")
        #endif
    }

    // MARK: - Organizations

    private static let orgSpecs: [(name: String, branch: ServiceBranch?, code: String)] = [
        ("Officer Selection Officer", .marineCorps, "OSODEMO1"),
        ("1st Platoon A Co.", .marineCorps, "1PLATOON"),
        ("Family Runners", nil, "FAMRUN01")
    ]

    private static func seedOrganizations(context: ModelContext, profile: UserProfile) {
        let existing = (try? context.fetch(FetchDescriptor<Organization>())) ?? []
        for spec in orgSpecs {
            if existing.contains(where: { $0.name == spec.name }) {
                // Ensure organizer membership exists.
                if let org = existing.first(where: { $0.name == spec.name }) {
                    ensureMembership(context: context, orgID: org.id, userID: profile.id, role: .organizer)
                }
                continue
            }
            let org = Organization(
                name: spec.name,
                inviteCode: spec.code,
                visibility: .private,
                serviceBranch: spec.branch
            )
            context.insert(org)
            ensureMembership(context: context, orgID: org.id, userID: profile.id, role: .organizer)
        }
    }

    private static func ensureMembership(
        context: ModelContext,
        orgID: UUID,
        userID: UUID,
        role: OrganizationRole
    ) {
        let all = (try? context.fetch(FetchDescriptor<OrganizationMembership>())) ?? []
        if all.contains(where: { $0.organizationID == orgID && $0.userID == userID }) { return }
        context.insert(OrganizationMembership(organizationID: orgID, userID: userID, role: role))
    }

    // MARK: - 20 personas + random org memberships

    private static func ensureDemoPersonasAndMemberships(context: ModelContext, profile: UserProfile) {
        let personas = makePersonas()
        leaderboardPersonas = personas
        let existingProfiles = (try? context.fetch(FetchDescriptor<UserProfile>())) ?? []
        var byID = Dictionary(uniqueKeysWithValues: existingProfiles.map { ($0.id, $0) })

        for persona in personas {
            if byID[persona.id] == nil {
                let p = UserProfile(
                    id: persona.id,
                    name: persona.name,
                    username: "demo_\(persona.username)",
                    birthYear: 1990 + abs(persona.username.hashValue % 12),
                    heightCm: 170 + Double(abs(persona.username.hashValue % 20)),
                    weightKg: 65 + Double(abs(persona.username.hashValue % 25)),
                    gender: abs(persona.username.hashValue) % 2 == 0 ? .male : .female,
                    userType: .civilian,
                    serviceBranch: .marineCorps,
                    cognitoSub: "demo:\(persona.username)",
                    isAccountValidated: true
                )
                context.insert(p)
                byID[persona.id] = p
            }
        }

        let orgs = (try? context.fetch(FetchDescriptor<Organization>())) ?? []
        guard orgs.count >= 1 else { return }
        var rng = SeededRNG(seed: 99)

        for persona in personas {
            // Each persona joins 1–3 random orgs as member.
            let count = 1 + rng.nextInt(in: 0...2)
            let shuffled = orgs.shuffled(using: &rng)
            for org in shuffled.prefix(count) {
                ensureMembership(context: context, orgID: org.id, userID: persona.id, role: .member)
            }
        }
        // Ensure user remains organizer on all three.
        for org in orgs where orgSpecs.contains(where: { $0.name == org.name }) {
            ensureMembership(context: context, orgID: org.id, userID: profile.id, role: .organizer)
        }
    }

    // MARK: - Bulletins, challenges, activity

    private static func seedBulletinsChallengesAndActivity(context: ModelContext, profile: UserProfile) {
        let orgs = (try? context.fetch(FetchDescriptor<Organization>())) ?? []
        let oso = orgs.first { $0.name.localizedCaseInsensitiveContains("Officer Selection") }
        let platoon = orgs.first { $0.name.localizedCaseInsensitiveContains("Platoon") }
        let family = orgs.first { $0.name.localizedCaseInsensitiveContains("Family") }
        let author = profile.name.isEmpty ? "Organizer" : profile.name

        let bulletins = (try? context.fetch(FetchDescriptor<OrganizationBulletin>())) ?? []
        let challenges = (try? context.fetch(FetchDescriptor<OrganizationChallenge>())) ?? []
        let events = (try? context.fetch(FetchDescriptor<OrganizationActivityEvent>())) ?? []

        // OSO — mock PFT bulletin
        if let oso {
            let hasMockPFT = bulletins.contains {
                $0.organizationID == oso.id && $0.title.localizedCaseInsensitiveContains("Mock PFT")
            }
            if !hasMockPFT {
                let pftDate = Calendar.current.date(byAdding: .day, value: 21, to: .now) ?? .now
                let mockDate = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
                let pftFmt = DateFormatter()
                pftFmt.dateStyle = .long
                context.insert(OrganizationBulletin(
                    organizationID: oso.id,
                    title: "Mock PFT — prepare for official PFT",
                    body: """
                    All applicants: we will run a MOCK PFT on \(pftFmt.string(from: mockDate)) at 0600 (track). \
                    Use this as a diagnostic before the official PFT on \(pftFmt.string(from: pftDate)). \
                    Bring PT gear, water, and your score sheet. Pull-ups / push-ups, crunches, and 3-mile run. \
                    Questions to your OSO.
                    """,
                    author: author,
                    postedAt: Calendar.current.date(byAdding: .hour, value: -18, to: .now) ?? .now
                ))
            }
        }

        // Family — fastest 5K challenge
        if let family {
            let has5k = challenges.contains {
                $0.organizationID == family.id && $0.title.localizedCaseInsensitiveContains("5k")
            }
            if !has5k {
                context.insert(OrganizationChallenge(
                    organizationID: family.id,
                    title: "Who can run the fastest 5K?",
                    details: """
                    Log a 5K (3.1 mi) run this month. Fastest finish time wins bragging rights and posts on the Family Runners board. \
                    GPS or treadmill OK. One official attempt per person — tag your effort score when you finish.
                    """,
                    author: author,
                    kind: .custom,
                    dueAt: Calendar.current.date(byAdding: .day, value: 28, to: .now)
                ))
            }
            if !bulletins.contains(where: { $0.organizationID == family.id }) {
                context.insert(OrganizationBulletin(
                    organizationID: family.id,
                    title: "Weekend Family 5K meet-up",
                    body: "Optional group start Saturday 0800 at the park pavilion. Strollers welcome. Cooler on site.",
                    author: author,
                    postedAt: Calendar.current.date(byAdding: .day, value: -2, to: .now) ?? .now
                ))
            }
        }

        // Platoon — mileage challenge
        if let platoon {
            let hasMiles = challenges.contains {
                $0.organizationID == platoon.id && $0.title.localizedCaseInsensitiveContains("Mileage")
            }
            if !hasMiles {
                context.insert(OrganizationChallenge(
                    organizationID: platoon.id,
                    title: "Weekly Mileage — 15 mi",
                    details: "Log at least 15 miles this week. Any run mode counts. Post your week summary.",
                    author: author,
                    kind: .custom,
                    dueAt: Calendar.current.date(byAdding: .day, value: 5, to: .now)
                ))
            }
        }

        // Activity log per org (skip if already populated)
        for org in orgs {
            let orgEvents = events.filter { $0.organizationID == org.id }
            if orgEvents.count >= 6 { continue }
            seedActivity(for: org, context: context, profile: profile)
        }
    }

    private static func seedActivity(for org: Organization, context: ModelContext, profile: UserProfile) {
        let memberships = ((try? context.fetch(FetchDescriptor<OrganizationMembership>())) ?? [])
            .filter { $0.organizationID == org.id }
        let memberIDs = memberships.compactMap(\.userID)
        let profiles = ((try? context.fetch(FetchDescriptor<UserProfile>())) ?? [])
            .filter { memberIDs.contains($0.id) && $0.isDemoPersona }

        var rng = SeededRNG(seed: UInt64(abs(org.name.hashValue)))
        let pool = profiles.isEmpty ? makePersonas().map(\.name) : profiles.map(\.name)
        let names = Array(pool.shuffled(using: &rng).prefix(8))

        let templates: [(String) -> String] = [
            { "\($0) completed a \(String(format: "%.1f", 2.5 + Double(abs($0.hashValue % 30)) / 10.0)) mi run" },
            { "\($0) finished MCCS HITT — Warrior Cardio (effort logged)" },
            { "\($0) logged a recovery jog" },
            { "\($0) joined \(org.name)" },
            { "\($0) completed a 5K attempt" },
            { "\($0) posted a PR on the 3-mile" },
            { "\($0) finished Strength Endurance HITT" },
            { "\($0) checked in for unit PT" }
        ]

        // Org-flavored extras
        var extras: [String] = []
        if org.name.localizedCaseInsensitiveContains("Officer") {
            extras = [
                "\(profile.name.isEmpty ? "Organizer" : profile.name) posted Mock PFT bulletin",
                "\(names.first ?? "Applicant") registered for mock PFT diagnostic",
                "\(names.dropFirst().first ?? "Applicant") completed practice pull-ups set"
            ]
        } else if org.name.localizedCaseInsensitiveContains("Family") {
            extras = [
                "\(profile.name.isEmpty ? "Organizer" : profile.name) opened Fastest 5K challenge",
                "\(names.first ?? "Runner") entered the Fastest 5K challenge",
                "\(names.dropFirst().first ?? "Runner") logged a family park loop"
            ]
        } else if org.name.localizedCaseInsensitiveContains("Platoon") {
            extras = [
                "\(profile.name.isEmpty ? "Organizer" : profile.name) set Weekly Mileage — 15 mi",
                "\(names.first ?? "Marine") completed fireteam formation run",
                "\(names.dropFirst().first ?? "Marine") logged boots & utes ruck recovery"
            ]
        }

        var day = 0
        for (i, name) in names.enumerated() {
            let summary = templates[i % templates.count](name)
            let when = Calendar.current.date(byAdding: .hour, value: -(6 + day * 5), to: .now) ?? .now
            context.insert(OrganizationActivityEvent(
                organizationID: org.id,
                actorDisplayName: name,
                summary: summary,
                occurredAt: when
            ))
            day += 1
        }
        for (i, line) in extras.enumerated() {
            let when = Calendar.current.date(byAdding: .hour, value: -(2 + i * 3), to: .now) ?? .now
            let actor = line.split(separator: " ").first.map(String.init) ?? "Member"
            context.insert(OrganizationActivityEvent(
                organizationID: org.id,
                actorDisplayName: actor,
                summary: line,
                occurredAt: when
            ))
        }
    }

    // MARK: - User runs + HIIT

    private static func seedUserRunsAndWorkouts(context: ModelContext, profile: UserProfile) {
        let existing = ((try? context.fetch(FetchDescriptor<RunSession>())) ?? []).filter { $0.endedAt != nil }
        if existing.count >= 8 { return }

        let distanceSpecs: [(miles: Double, paceMin: Double, daysAgo: Int)] = [
            (3.1, 8.35, 1),
            (4.0, 8.5, 2),
            (5.0, 8.6, 4),
            (2.5, 8.2, 5),
            (6.0, 8.75, 7),
            (3.5, 8.4, 9),
            (4.5, 8.55, 11),
            (5.2, 8.65, 14)
        ]
        for spec in distanceSpecs {
            context.insert(makeDistanceSession(
                miles: spec.miles,
                paceMinutes: spec.paceMin,
                daysAgo: spec.daysAgo,
                effort: randomEffort(base: 3)
            ))
        }

        for (i, template) in hittTemplates.enumerated() {
            context.insert(makeHIITSession(
                template: template,
                daysAgo: 3 + i * 4,
                roundsCompleted: template.rounds,
                effort: randomEffort(base: 4)
            ))
            if let json = template.encodeJSON() {
                context.insert(SavedWorkout(
                    title: templateTitle(template),
                    authorDisplayName: profile.name.isEmpty ? "You" : profile.name,
                    mode: .hiit,
                    configJSON: json
                ))
            }
        }
    }

    private static func templateTitle(_ t: HIITWorkoutTemplate) -> String {
        switch t.rounds {
        case 6: return "MCCS HITT — Warrior Cardio"
        case 5: return "MCCS HITT — Strength Endurance"
        case 4: return "MCCS HITT — 30/30 Intervals"
        default: return "MCCS HITT — Station Circuit"
        }
    }

    private static var hittTemplates: [HIITWorkoutTemplate] {
        [
            HIITWorkoutTemplate(
                segments: [
                    HIITSegment(title: "Warm-up Jog", kind: .interval, durationSeconds: 180),
                    HIITSegment(title: "Sprint", kind: .interval, durationSeconds: 30),
                    HIITSegment(title: "Walk Recover", kind: .interval, durationSeconds: 60),
                    HIITSegment(title: "Burpees", kind: .reps, durationSeconds: 0, repCount: 15),
                    HIITSegment(title: "Rest", kind: .interval, durationSeconds: 45),
                    HIITSegment(title: "Cool-down Walk", kind: .interval, durationSeconds: 120)
                ],
                rounds: 6
            ),
            HIITWorkoutTemplate(
                segments: [
                    HIITSegment(title: "Warm-up", kind: .interval, durationSeconds: 120),
                    HIITSegment(title: "Push-ups", kind: .reps, durationSeconds: 0, repCount: 20),
                    HIITSegment(title: "Rest", kind: .interval, durationSeconds: 30),
                    HIITSegment(title: "Air Squats", kind: .reps, durationSeconds: 0, repCount: 25),
                    HIITSegment(title: "Rest", kind: .interval, durationSeconds: 30),
                    HIITSegment(title: "Mountain Climbers", kind: .interval, durationSeconds: 40),
                    HIITSegment(title: "Rest", kind: .interval, durationSeconds: 40),
                    HIITSegment(title: "Plank", kind: .interval, durationSeconds: 45)
                ],
                rounds: 5
            ),
            HIITWorkoutTemplate(
                segments: [
                    HIITSegment(title: "Warm-up", kind: .interval, durationSeconds: 120),
                    HIITSegment(title: "Hard Effort", kind: .interval, durationSeconds: 30),
                    HIITSegment(title: "Easy Jog", kind: .interval, durationSeconds: 30),
                    HIITSegment(title: "Cool-down", kind: .interval, durationSeconds: 90)
                ],
                rounds: 4
            )
        ]
    }

    // MARK: - Leaderboard personas

    private static let demoNames: [(String, String)] = [
        ("Marcus Hale", "mhale"),
        ("Ava Chen", "achen_run"),
        ("Diego Morales", "dmorales"),
        ("Jordan Blake", "jblake"),
        ("Priya Nair", "pnair"),
        ("Sam Okonkwo", "sokonkwo"),
        ("Riley Quinn", "rquinn"),
        ("Elena Vasquez", "evasquez"),
        ("Chris Patel", "cpatel"),
        ("Taylor Brooks", "tbrooks"),
        ("Morgan Lee", "mlee_fit"),
        ("Alex Rivera", "arivera"),
        ("Jamie Torres", "jtorres"),
        ("Casey Nguyen", "cnguyen"),
        ("Reese Kim", "rkim"),
        ("Cameron Ortiz", "cortiz"),
        ("Drew Santos", "dsantos"),
        ("Harper Mills", "hmills"),
        ("Logan Price", "lprice"),
        ("Skyler Dunn", "sdunn")
    ]

    static func fallbackPersonas() -> [LeaderboardPersona] {
        makePersonas()
    }

    private static func makePersonas() -> [LeaderboardPersona] {
        var rng = SeededRNG(seed: 42)
        return demoNames.enumerated().map { index, pair in
            let miles = 8.0 + Double(rng.nextInt(in: 0...200)) / 10.0
            let pace = TimeInterval(460 + rng.nextInt(in: 0...120))
            return LeaderboardPersona(
                id: stablePersonaID(index: index),
                name: pair.0,
                username: pair.1,
                distanceMilesWeek: miles,
                paceSecondsPerMile: pace
            )
        }
    }

    private static func stablePersonaID(index: Int) -> UUID {
        // Fixed UUIDs so memberships survive relaunch.
        UUID(uuidString: String(format: "A1B2C3D4-E5F6-4789-A123-0000000000%02d", index + 1)) ?? UUID()
    }

    // MARK: - Session builders

    private static func makeDistanceSession(
        miles: Double,
        paceMinutes: Double,
        daysAgo: Int,
        effort: EffortRatingInputs
    ) -> RunSession {
        let distanceMeters = miles * mileMeters
        let paceSeconds = paceMinutes * 60
        let durationSeconds = paceSeconds * miles
        let endedAt = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
        let startedAt = endedAt.addingTimeInterval(-durationSeconds)
        return RunSession(
            startedAt: startedAt,
            endedAt: endedAt,
            distanceMeters: distanceMeters,
            durationSeconds: durationSeconds,
            averagePaceSecondsPerMile: paceSeconds,
            runMode: .distance,
            gpsEnabled: true,
            treadmillMode: false,
            route: syntheticRoute(
                distanceMeters: distanceMeters,
                durationSeconds: durationSeconds,
                startedAt: startedAt,
                basePaceSeconds: paceSeconds
            ),
            heartRateSamples: syntheticHR(duration: durationSeconds, baseBPM: 148),
            effortRating: effort
        )
    }

    private static func makeHIITSession(
        template: HIITWorkoutTemplate,
        daysAgo: Int,
        roundsCompleted: Int,
        effort: EffortRatingInputs
    ) -> RunSession {
        let workSeconds = template.segments.reduce(0.0) { partial, seg in
            if seg.kind == .reps { return partial + 45 }
            return partial + seg.durationSeconds
        } * Double(max(1, roundsCompleted))
        let durationSeconds = max(900, workSeconds)
        let miles = 2.2 + Double(daysAgo % 3) * 0.4
        let distanceMeters = miles * mileMeters
        let paceSeconds = durationSeconds / miles
        let endedAt = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
        let startedAt = endedAt.addingTimeInterval(-durationSeconds)
        let events: [IntervalEvent] = template.segments.enumerated().map { i, seg in
            IntervalEvent(
                segmentIndex: i,
                title: seg.title,
                kindRaw: seg.kind.rawValue,
                startedAtOffset: Double(i) * 60
            )
        }
        return RunSession(
            startedAt: startedAt,
            endedAt: endedAt,
            distanceMeters: distanceMeters,
            durationSeconds: durationSeconds,
            averagePaceSecondsPerMile: paceSeconds,
            runMode: .hiit,
            gpsEnabled: true,
            treadmillMode: false,
            route: syntheticRoute(
                distanceMeters: distanceMeters,
                durationSeconds: durationSeconds,
                startedAt: startedAt,
                basePaceSeconds: paceSeconds
            ),
            hiitRoundsCompleted: roundsCompleted,
            heartRateSamples: syntheticHR(duration: durationSeconds, baseBPM: 158),
            intervalEvents: events,
            workoutConfigJSON: template.encodeJSON(),
            effortRating: effort
        )
    }

    private static func randomEffort(base: Int) -> EffortRatingInputs {
        let e = min(5, max(1, base + Int.random(in: -1...1)))
        let breath = min(5, max(1, e + Int.random(in: -1...1)))
        let fatigue = min(5, max(1, e + Int.random(in: -1...0)))
        let score = Double(e + breath + fatigue) / 3.0 * 20.0
        return EffortRatingInputs(
            effortGiven: e,
            shortnessOfBreath: breath,
            muscleFatigue: fatigue,
            computedScore: score,
            averageHeartRateBPM: 140 + e * 6,
            hrIntensityFraction: 0.55 + Double(e) * 0.06
        )
    }

    /// Loop route whose length and clock match the run: a point every ~5 s, about a mile per lap, pace easing
    /// ±6% so Run Analysis has a shape. (The old 60-point route covered ~0.5 mi whatever the distance, so every
    /// demo run read as standing still.)
    private static func syntheticRoute(
        distanceMeters: Double,
        durationSeconds: TimeInterval,
        startedAt: Date,
        basePaceSeconds: TimeInterval
    ) -> [RouteCoordinate] {
        let pointCount = max(60, Int(durationSeconds / 5))
        let steps = Double(pointCount - 1)
        let stepMeters = distanceMeters / steps
        let laps = max(1, (distanceMeters / mileMeters).rounded())
        let metersPerDegreeLat = 111_320.0
        var lat = 30.4515
        var lon = -91.1871
        let metersPerDegreeLon = metersPerDegreeLat * cos(lat * .pi / 180)
        let paces = (0..<pointCount).map { basePaceSeconds * (1 + sin(Double($0) / steps * .pi * 4) * 0.06) }
        // Scale the uneven pace so the clock still ends at `durationSeconds`.
        let unscaled = paces.dropFirst().reduce(0) { $0 + stepMeters * $1 / mileMeters }
        let timeScale = unscaled > 0 ? durationSeconds / unscaled : 1

        var route: [RouteCoordinate] = []
        route.reserveCapacity(pointCount)
        var elapsed: TimeInterval = 0
        for index in 0..<pointCount {
            if index > 0 {
                let heading = Double(index) / steps * .pi * 2 * laps
                lat += stepMeters * cos(heading) / metersPerDegreeLat
                lon += stepMeters * sin(heading) / metersPerDegreeLon
                elapsed += stepMeters * paces[index] / mileMeters * timeScale
            }
            route.append(RouteCoordinate(
                latitude: lat,
                longitude: lon,
                timestamp: startedAt.addingTimeInterval(elapsed),
                speedMetersPerSecond: mileMeters / (paces[index] * timeScale)
            ))
        }
        return route
    }

    private static func syntheticHR(duration: TimeInterval, baseBPM: Double) -> [HeartRateSample] {
        let step: TimeInterval = 15
        var samples: [HeartRateSample] = []
        var t: TimeInterval = 0
        while t < duration {
            samples.append(HeartRateSample(offsetSeconds: t, bpm: baseBPM + sin(t / 90) * 12))
            t += step
        }
        return samples
    }
}

// MARK: - Seeded shuffle / RNG

private struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 1 : seed }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1
        return state
    }
    mutating func nextInt(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(next() % span)
    }
}

private extension Array {
    func shuffled(using rng: inout SeededRNG) -> [Element] {
        var copy = self
        for i in stride(from: copy.count - 1, through: 1, by: -1) {
            let j = rng.nextInt(in: 0...i)
            copy.swapAt(i, j)
        }
        return copy
    }
}
