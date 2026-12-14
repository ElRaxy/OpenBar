// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics
import Foundation

/// The companion's model: its preferences, faces, outlines and strolls, and
/// the drop that carries the Command Bar out of the island.
enum NotchMascotTests {
    static func run(_ suite: TestSuite) {
        preferenceContracts(suite)
        pixelContracts(suite)
        signContracts(suite)
        faceContracts(suite)
        eyeContracts(suite)
        sizeContracts(suite)
        trackContracts(suite)
        clearanceContracts(suite)
        noticeContracts(suite)
        strollContracts(suite)
        homecomingContracts(suite)
        cameoContracts(suite)
        farewellContracts(suite)
        crossContracts(suite)
        arriveContracts(suite)
        lingerContracts(suite)
        hidingContracts(suite)
        previewContracts(suite)
        countdownContracts(suite)
        activityTrackContracts(suite)
        reactionContracts(suite)
        sideContracts(suite)
        commandBarContracts(suite)
        dropletContracts(suite)
        calendarContracts(suite)
    }

    private static func calendarContracts(_ suite: TestSuite) {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func event(_ id: String, _ offset: TimeInterval) -> NotchCalendarEvent {
            NotchCalendarEvent(id: id, title: id, calendar: "Personal", start: start.addingTimeInterval(offset),
                               end: start.addingTimeInterval(offset + 1800), allDay: false, location: "")
        }
        let meeting = event("meeting", 0), next = event("next", 900)
        let counting = NotchCalendarCountdown(event: meeting, ongoing: false)
        let began = { NotchMascotSupport.eventBegan(from: counting, to: $0, at: start.addingTimeInterval($1)) }
        suite.expect(began(NotchCalendarCountdown(event: meeting, ongoing: true), 0.5) && began(nil, 1)
                     && began(NotchCalendarCountdown(event: next, ongoing: false), -0.8),
                     "the companion bounces as the event it counted down to begins, whatever the island shows next")
        suite.expect(NotchMascotSupport.timerReaction(finishing: .timer) == .surprised
                     && NotchMascotSupport.timerReaction(finishing: .focus) == .celebrate
                     && NotchMascotSupport.timerReaction(finishing: .shortBreak) == .ready
                     && NotchMascotSupport.timerReaction(finishing: .longBreak) == .ready,
                     "a timer's ring startles it, a finished focus session makes it glad and a break's end gets it ready")
        suite.expect(NotchMascotSupport.powerReaction(pluggedIn: true, charged: false, low: false) == .love
                     && NotchMascotSupport.powerReaction(pluggedIn: false, charged: true, low: false) == .celebrate
                     && NotchMascotSupport.powerReaction(pluggedIn: false, charged: false, low: true) == .yawn
                     && NotchMascotSupport.powerReaction(pluggedIn: false, charged: false, low: false) == nil,
                     "the charger going in makes it glad, a full battery makes it cheer, a low one tires it, and unplugging is no news")
        suite.expect(!began(nil, -120) && !began(NotchCalendarCountdown(event: next, ongoing: false), -300)
                     && !began(nil, 600) && !began(NotchCalendarCountdown(event: meeting, ongoing: false), 1)
                     && !NotchMascotSupport.eventBegan(from: NotchCalendarCountdown(event: meeting, ongoing: true), to: nil,
                                                       at: start.addingTimeInterval(1800)),
                     "an event moved or removed before it starts, a start slept through or an event ending is no news")
    }

    private static func preferenceContracts(_ suite: TestSuite) {
        let domain = "com.openbar.tests.notch-mascot"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        for (key, value) in Defaults.registeredDefaults where key.hasPrefix("notch") { defaults.set(value, forKey: key) }
        for (key, value) in AppFeature.availabilityDefaults { defaults.set(value, forKey: key) }
        defaults.set(true, forKey: AppFeature.notch.availabilityKey)
        defaults.set(true, forKey: AppFeature.commandBar.availabilityKey)

        defaults.set(true, forKey: DefaultsKey.notchEnabled)
        suite.expect(!NotchMascotSupport.isEnabled(in: defaults) && !NotchMascotSupport.visits(in: defaults)
                     && NotchMascotSupport.commandBarStyle(in: defaults) == nil,
                     "the companion is opt-in, and the Command Bar keeps its own window until it is on")
        defaults.set(true, forKey: DefaultsKey.notchMascotEnabled)
        suite.expect(!NotchMascotSupport.isEnabled(in: defaults) && !NotchMascotSupport.reacts(in: defaults),
                     "switched on but not installed on the Features page, it stays away")
        defaults.set(false, forKey: DefaultsKey.notchMascotEnabled)
        defaults.set(true, forKey: AppFeature.notchMascot.availabilityKey)
        suite.expect(!NotchMascotSupport.isEnabled(in: defaults),
                     "installed, it still waits for its switch")
        suite.expect(NotchMascotSupport.look(in: defaults) == .standard
                     && NotchMascotLook.standard == NotchMascotLook(texture: .plush, palette: .pearl, item: .helmet),
                     "older preferences start as the bean's standard look")
        defaults.set(true, forKey: DefaultsKey.notchMascotEnabled)
        suite.expect(NotchMascotSupport.isEnabled(in: defaults) && NotchMascotSupport.visits(in: defaults)
                     && NotchMascotSupport.reacts(in: defaults)
                     && NotchMascotSupport.commandBarStyle(in: defaults) == .droplet,
                     "turned on, it visits now and then, reacts, and the Command Bar falls from the island as a drop")
        defaults.set(false, forKey: DefaultsKey.notchMascotReactions)
        suite.expect(NotchMascotSupport.isEnabled(in: defaults) && !NotchMascotSupport.reacts(in: defaults)
                     && NotchMascotSupport.visits(in: defaults),
                     "its reactions can be turned off while it still rests and visits")
        defaults.set(true, forKey: DefaultsKey.notchMascotReactions)
        defaults.set(false, forKey: AppFeature.notchMascot.availabilityKey)
        suite.expect(!NotchMascotSupport.isEnabled(in: defaults) && !NotchMascotSupport.visits(in: defaults)
                     && !NotchMascotSupport.reacts(in: defaults) && NotchMascotSupport.commandBarStyle(in: defaults) == nil,
                     "uninstalled, it leaves the island and the Command Bar keeps its own window")
        defaults.set(true, forKey: AppFeature.notchMascot.availabilityKey)
        defaults.set(NotchCommandBarStyle.island.rawValue, forKey: DefaultsKey.notchCommandBarStyle)
        suite.expect(NotchMascotSupport.commandBarStyle(in: defaults) == .island, "the bar can open inside the island instead")
        defaults.set("puddle", forKey: DefaultsKey.notchCommandBarStyle)
        suite.expect(NotchMascotSupport.commandBarStyle(in: defaults) == .droplet, "an unknown style falls back to the drop")
        defaults.set(false, forKey: DefaultsKey.notchCommandBar)
        suite.expect(NotchMascotSupport.commandBarStyle(in: defaults) == nil, "turned off, the bar keeps its own window")
        defaults.set(true, forKey: DefaultsKey.notchCommandBar)
        defaults.set(false, forKey: AppFeature.commandBar.availabilityKey)
        suite.expect(NotchMascotSupport.commandBarStyle(in: defaults) == nil,
                     "a Command Bar taken off the Features page never comes out of the island")
        defaults.set(true, forKey: AppFeature.commandBar.availabilityKey)
        defaults.set(false, forKey: DefaultsKey.notchMascotVisits)
        suite.expect(NotchMascotSupport.isEnabled(in: defaults) && !NotchMascotSupport.visits(in: defaults),
                     "visits can be turned off while it still rests")
        defaults.set(true, forKey: DefaultsKey.notchMascotVisits)
        defaults.set(false, forKey: DefaultsKey.notchEnabled)
        suite.expect(!NotchMascotSupport.isEnabled(in: defaults) && !NotchMascotSupport.visits(in: defaults)
                     && NotchMascotSupport.commandBarStyle(in: defaults) == nil,
                     "without the island there is no companion and no bar from it")
        defaults.set(true, forKey: DefaultsKey.notchEnabled)
        defaults.set(NotchMascotTexture.knit.rawValue, forKey: DefaultsKey.notchMascotTexture)
        defaults.set(NotchMascotItem.crown.rawValue, forKey: DefaultsKey.notchMascotItem)
        defaults.set(NotchMascotPalette.lilac.rawValue, forKey: DefaultsKey.notchMascotPalette)
        suite.expect(NotchMascotSupport.look(in: defaults) == NotchMascotLook(texture: .knit, palette: .lilac, item: .crown),
                     "an older choice of material, color and head item is still read, harmlessly")
        defaults.set("cube", forKey: DefaultsKey.notchMascotTexture)
        defaults.set("neon", forKey: DefaultsKey.notchMascotPalette)
        defaults.set("dragon", forKey: DefaultsKey.notchMascotItem)
        suite.expect(NotchMascotSupport.look(in: defaults) == .standard, "unknown values from a newer backup fall back")

        let keys = [DefaultsKey.notchMascotEnabled, DefaultsKey.notchMascotVisits, DefaultsKey.notchMascotReactions,
                    DefaultsKey.notchCommandBar,
                    DefaultsKey.notchCommandBarStyle, DefaultsKey.notchMascotSide, DefaultsKey.notchMascotVisitFrequency,
                    DefaultsKey.notchMascotHidesWhenIdle]
        suite.expect(keys.allSatisfy { Defaults.registeredDefaults[$0] != nil && $0.hasPrefix("notch") }
                     && SettingsBackupSupport.exportKeys().isSuperset(of: keys),
                     "every companion preference travels in a settings backup with the island's")
        suite.expect(["pearl", "mint", "peach", "lilac", "lemon", "rose", "sky"].allSatisfy { NotchMascotPalette(rawValue: $0) != nil },
                     "every color saved before is still read by its name")
        migrationContracts(suite)
        let normal = NotchMascotVisitFrequency.normal.delay
        suite.expect(NotchMascotSupport.nextVisitDelay(.normal, random: 0) == normal.lowerBound
                     && NotchMascotSupport.nextVisitDelay(.normal, random: 1) == normal.upperBound
                     && NotchMascotSupport.nextVisitDelay(.normal, random: 7) == normal.upperBound
                     && NotchMascotVisitFrequency.allCases.allSatisfy { $0.delay.lowerBound >= 60 },
                     "visits come minutes apart, never on a fast beat")
        suite.expect(NotchMascotVisitFrequency.rare.delay.lowerBound > normal.upperBound
                     && NotchMascotVisitFrequency.frequent.delay.upperBound < normal.lowerBound,
                     "rare visits come later than normal ones, frequent ones sooner")
        suite.expect(NotchMascotSupport.visitFrequency(in: defaults) == .normal && NotchMascotSupport.side(in: defaults) == .left,
                     "visits come at the normal pace, beside the camera's left, unless chosen otherwise")
        defaults.set(NotchMascotVisitFrequency.rare.rawValue, forKey: DefaultsKey.notchMascotVisitFrequency)
        defaults.set(NotchMascotSide.right.rawValue, forKey: DefaultsKey.notchMascotSide)
        suite.expect(NotchMascotSupport.visitFrequency(in: defaults) == .rare && NotchMascotSupport.side(in: defaults) == .right,
                     "the pace and the side are read as chosen")
        let lowPower = NotchMascotSupport.blinkInterval(lowPower: true), awake = NotchMascotSupport.blinkInterval(lowPower: false)
        suite.expect(lowPower.lowerBound >= awake.lowerBound * 2 && lowPower.upperBound >= awake.upperBound * 2,
                     "in Low Power Mode it blinks half as often")
        suite.expect(NotchMascotSupport.blinksBeforeSleep(hour: 23) < NotchMascotSupport.blinksBeforeSleep(hour: 14)
                     && NotchMascotSupport.blinksBeforeSleep(hour: 3) < NotchMascotSupport.blinksBeforeSleep(hour: 9)
                     && NotchMascotSupport.blinksBeforeSleep(hour: 6) == NotchMascotSupport.blinksBeforeSleep(hour: 21),
                     "late at night it grows sleepy sooner")
        suite.expect(NotchMascotSupport.greeting(random: 0) == .happy && NotchMascotSupport.greeting(random: 0.5) == .wink
                     && NotchMascotSupport.greeting(random: 0.99) == .love && NotchMascotSupport.greeting(random: 3) == .love,
                     "a visit says hello happy, with a wink or in love")
    }

    /// Someone who picked the old pearl ball family or the robot starts with
    /// the closest new look; where it rests and how often it visits stay.
    private static func migrationContracts(_ suite: TestSuite) {
        let domain = "com.openbar.tests.notch-mascot-migration"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        func migrate(style: String?, shape: String?, palette: String? = nil) -> NotchMascotLook {
            defaults.removePersistentDomain(forName: domain)
            if let style { defaults.set(style, forKey: DefaultsKey.notchMascotLegacyStyle) }
            if let shape { defaults.set(shape, forKey: DefaultsKey.notchMascotLegacyShape) }
            if let palette { defaults.set(palette, forKey: DefaultsKey.notchMascotPalette) }
            defaults.set(NotchMascotSide.right.rawValue, forKey: DefaultsKey.notchMascotSide)
            defaults.set(NotchMascotVisitFrequency.frequent.rawValue, forKey: DefaultsKey.notchMascotVisitFrequency)
            Defaults.migrateCompanionLook(in: defaults)
            return NotchMascotSupport.look(in: defaults)
        }
        suite.expect(migrate(style: "robot", shape: "pill", palette: "mint")
                     == NotchMascotLook(texture: .clay, palette: .mint, item: .helmet),
                     "the robot becomes clay in the helmet, in its own color")
        suite.expect(migrate(style: "minimal", shape: "ball", palette: "lilac")
                     == NotchMascotLook(texture: .plush, palette: .lilac, item: .none)
                     && migrate(style: nil, shape: "egg")
                     == NotchMascotLook(texture: .gummy, palette: NotchMascotLook.standard.palette, item: .none)
                     && migrate(style: "minimal", shape: "pill").texture == .knit
                     && migrate(style: "minimal", shape: "squircle").texture == .clay,
                     "each old shape becomes what it is made of now, with nothing on its head")
        suite.expect(NotchMascotSupport.side(in: defaults) == .right
                     && NotchMascotSupport.visitFrequency(in: defaults) == .frequent,
                     "its side and how often it visits stay as they were")
        suite.expect(defaults.string(forKey: DefaultsKey.notchMascotLegacyStyle) == nil
                     && defaults.string(forKey: DefaultsKey.notchMascotLegacyShape) == nil,
                     "the old keys go once read, so a later choice is never undone")
        suite.expect(migrate(style: "dragon", shape: "cube", palette: "neon") == .standard
                     && migrate(style: nil, shape: nil) == .standard,
                     "unknown old values, or none, start with the new companion and nothing crashes")
        defaults.removePersistentDomain(forName: domain)
        defaults.set(NotchMascotTexture.gummy.rawValue, forKey: DefaultsKey.notchMascotTexture)
        Defaults.migrateCompanionLook(in: defaults)
        suite.expect(NotchMascotSupport.look(in: defaults).texture == .gummy,
                     "a look picked after the change is left alone")
    }

    private static func faceContracts(_ suite: TestSuite) {
        suite.expect(NotchMascotMood.idle.expression.blinks && NotchMascotMood.searching.expression.blinks
                     && !NotchMascotMood.happy.expression.blinks && !NotchMascotMood.love.expression.blinks
                     && !NotchMascotMood.sleepy.expression.blinks && !NotchMascotMood.wink.expression.blinks,
                     "open eyes blink now and then; smiling, heart and sleepy eyes do not")
        suite.expect(NotchMascotMood.wink.expression.left != NotchMascotMood.wink.expression.right
                     && NotchMascotMood.confused.expression.left != NotchMascotMood.confused.expression.right
                     && NotchMascotMood.thinking.expression.gaze.y < 0,
                     "a wink closes one eye, confusion squints one and thinking looks up")
        var expressions: [NotchMascotExpression] = []
        for mood in NotchMascotMood.allCases where !expressions.contains(mood.expression) {
            expressions.append(mood.expression)
        }
        suite.expect(expressions.count == NotchMascotMood.allCases.count, "every face is its own")
    }

    private static func trackContracts(_ suite: TestSuite) {
        for height: CGFloat in [24, 32, 38] {
            let track = NotchMascotSupport.track(stripWidth: 180 + 88, stripHeight: height, wing: 44, cameraWidth: 180,
                                                 floats: false, bodyHeight: height)
            suite.expect(track.rest - track.size / 2 >= 0 && track.rest + track.size / 2 <= 44 - 2
                         && track.hidden == 44...224 && (track.farSpot - 224) > 0 && track.farSpot < 268
                         && CGFloat(NotchMascotPixel.figureRows) * track.cell <= height - 3 + 0.001,
                         "at \(Int(height)) points it rests whole inside the wing, beside the camera and never under it")
        }
        let capsule = NotchMascotSupport.track(stripWidth: 76, stripHeight: 24, wing: 0, cameraWidth: 0,
                                               floats: true, bodyHeight: 20)
        let middle = NotchMascotPixel.boxMiddle(forFigureAt: 38, cell: capsule.cell)
        suite.expect(capsule.hidden == nil && abs(capsule.rest - middle) < 0.01 && capsule.signSide == 1
                     && CGFloat(NotchMascotPixel.figureRows) * capsule.cell <= 16 + 0.001
                     && capsule.farSpot > capsule.rest && capsule.farSpot + capsule.size / 2 <= 76,
                     "in a capsule its figure rests in the middle, with no camera to hide behind and its sign on the right")
        let left = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                            floats: false, bodyHeight: 32)
        let right = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32, side: .right)
        suite.expect(left.signSide == -1 && right.signSide == 1,
                     "its sign shows away from the camera: left of it in the left wing, right of it in the right")
        suite.expect(abs(left.hop(0.22) - min(left.size * 0.22, left.headroom)) < 0.001 && left.hop(5) == left.headroom
                     && left.headroom == (29 - CGFloat(NotchMascotPixel.figureRows) * left.cell) / 2,
                     "a hop lifts it no higher than the room left over its figure")
        let tight = NotchMascotSupport.track(stripWidth: 268, stripHeight: 24, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 24)
        suite.expect(tight.headroom == 0 && tight.hop(0.3) == 0,
                     "a strip its figure fills leaves it no room to hop, and it keeps still")
        suite.expect(NotchMascotSupport.fitTrack(stripWidth: 200, stripHeight: 32, wing: 6, cameraWidth: 188, floats: false,
                                                 bodyHeight: 32) == nil,
                     "a wing too narrow for it gives it no place at all")
    }

    /// The figure's top at a track's resting height, lifted `lift`.
    private static func figureTop(_ track: NotchMascotTrack, lift: CGFloat = 0) -> CGFloat {
        track.baseline - lift + CGFloat(NotchMascotPixel.figureTopRow - NotchMascotPixel.frameCells - 9) * track.cell
    }

    /// The pixel figure: built from the same rows of letters as Windows and
    /// Linux, the same size in every pose, and its own mirror image.
    private static func pixelContracts(_ suite: TestSuite) {
        let grid = NotchMascotPixel.grid
        suite.expect(NotchMascotPixel.figureTopRow == 1 && NotchMascotPixel.figureEndRow == 22
                     && NotchMascotPixel.figureRows == 21 && NotchMascotPixel.figureMiddleRowOffset == -0.5
                     && NotchMascotPixel.figureMiddleColumnOffset == -0.5 && NotchMascotPixel.footLineOffset == 10,
                     "the figure stands 21 rows tall, tip to toe, half a cell up and left of its square's middle")
        var drawn = true, inside = true
        for pose in NotchMascotPose.allCases {
            let cells = NotchMascotPixel.figureCells(pose)
            drawn = drawn && cells.count > 150 && Set(cells.map { [$0.x, $0.y] }).count == cells.count
            inside = inside && cells.allSatisfy { $0.x >= 0 && $0.y >= 0 && $0.x < grid && $0.y < grid }
                && cells.allSatisfy { $0.color == NotchMascotPixel.shadow || $0.y < NotchMascotPixel.figureEndRow }
        }
        suite.expect(drawn && inside, "every pose draws a whole figure, one colour a cell, inside its grid")
        func shape(_ pose: NotchMascotPose) -> Set<[Int]> { Set(NotchMascotPixel.figureCells(pose).map { [$0.x, $0.y] }) }
        func mirrored(_ cells: Set<[Int]>) -> Set<[Int]> { Set(cells.map { [grid - 1 - $0[0], $0[1]] }) }
        suite.expect([NotchMascotPose.rest, .cheer, .flex, .phones].allSatisfy { mirrored(shape($0)) == shape($0) },
                     "at rest, cheering, flexing or in its headphones it is its own mirror image")
        suite.expect(mirrored(shape(.stepLeft)) == shape(.stepRight) && shape(.stepLeft) != shape(.stepRight)
                     && NotchMascotPose.walk == [.stepLeft, .stepRight],
                     "its two steps are each other's mirror image, a foot up at a time")
        let rest = NotchMascotPixel.figureCells(.rest)
        let mask = rest.filter { $0.y <= 14 }
        suite.expect(!mask.isEmpty && rest.contains { $0.color == NotchMascotPixel.mask }
                     && rest.filter { $0.y == NotchMascotPixel.figureTopRow }.map(\.x) == [11],
                     "it wears the mask from the logo, its tip a single cell in its middle")
        suite.expect(NotchMascotPixel.figureRowSpans.count == NotchMascotPixel.figureEndRow
                     && NotchMascotPixel.figureRowSpans.prefix(NotchMascotPixel.figureTopRow).allSatisfy { $0 == nil },
                     "the rows it may draw in start at the tip of its mask and end at its shoes, its shadow left out")
        suite.expect(NotchMascotColor(hex: "#7FE7FF") == NotchMascotColor(red: 127 / 255, green: 231 / 255, blue: 1)
                     && NotchMascotColor(hex: "#000000") == NotchMascotColor(red: 0, green: 0, blue: 0),
                     "its colours are read as written")
    }

    /// Its signs: one for every reaction but waking up, a picture for each
    /// but those its pose says, and a pose and a light for each.
    private static func signContracts(_ suite: TestSuite) {
        suite.expect(NotchMascotReaction.allCases.allSatisfy { ($0.sign == nil) == ($0 == .wakeUp) }
                     && NotchMascotMoment.allCases.allSatisfy { ($0.sign == nil) == ($0 == .visit) },
                     "every reaction shows a sign but waking up, and every moment in Settings but a visit")
        suite.expect(NotchMascotMoment.micMuted.sign == .micOff && NotchMascotMoment.keepAwake.sign == .mug
                     && NotchMascotMoment.charging.sign == .bolt && NotchMascotMoment.lowBattery.sign == .battery
                     && NotchMascotMoment.unlocked.sign == .unlock && NotchMascotMoment.agents.sign == .sparkles
                     && NotchMascotMoment.screenshot.sign == .camera && NotchMascotMoment.music.sign == .note,
                     "each moment shows its own sign: a crossed-out microphone, a mug, a bolt, an open lock...")
        var pictures = true
        for sign in NotchMascotSign.allCases {
            let look = NotchMascotPixel.look(sign)
            guard let icon = NotchMascotPixel.icon(sign) else {
                pictures = pictures && (sign == .hourglass || sign == .mug) && look.pose != .rest
                continue
            }
            pictures = pictures && !icon.cells.isEmpty && icon.width <= 8 && icon.height <= 9
                && icon.cells.allSatisfy { $0.x >= 0 && $0.y >= 0 && $0.x < icon.width && $0.y < icon.height }
            for side in [-1, 1] {
                let place = NotchMascotPixel.signPlace(width: icon.width, height: icon.height, side: side)
                pictures = pictures && place.y >= NotchMascotPixel.figureTopRow
                    && (side > 0 ? place.x >= 21 : place.x + icon.width <= 2)
            }
        }
        suite.expect(pictures, "every sign draws beside its head, never above the tip of its mask; an hourglass and a mug are held")
        suite.expect(NotchMascotPixel.look(.note).pose == .phones && NotchMascotPixel.look(.camera).pose == .camera
                     && NotchMascotPixel.look(.sparkles).pose == .laptop && NotchMascotPixel.look(.check).tint != nil,
                     "a song puts its headphones on, a screenshot its camera in its hand, an agent its laptop")
        let event = NotchMascotReactionEvent(id: UUID(), reaction: .perk, start: 0)
        let asked = NotchMascotReactionEvent(id: UUID(), reaction: .perk, start: 0, sign: .some(.mug))
        let none = NotchMascotReactionEvent(id: UUID(), reaction: .perk, start: 0, sign: .some(nil))
        suite.expect(event.sign == .bang && asked.sign == .mug && none.sign == nil,
                     "a reaction shows its own sign unless what happened asks for another, or for none")
        let reach = NotchMascotPixel.companionReach(signSide: 0)
        let signed = NotchMascotPixel.companionReach(signSide: -1)
        suite.expect(reach.count == NotchMascotPixel.figureEndRow
                     && zip(reach, signed).allSatisfy { plain, with in
                         guard let plain else { return true }
                         guard let with else { return false }
                         return with.from <= plain.from && with.to == plain.to
                     }
                     && signed.compactMap { $0 }.map(\.from).min()! < reach.compactMap { $0 }.map(\.from).min()!,
                     "a sign on its left widens the room it takes on that side only")
    }

    /// Its eyes are cells too, mirrored, and blink by dropping to their bottom row.
    private static func eyeContracts(_ suite: TestSuite) {
        let eyes: [NotchMascotEye] = [.open, .closed, .happy, .heart, .sleepy, .wide, .squint, .determined]
        var mirrored = true, near = true, blinks = true
        for eye in eyes {
            let left = NotchMascotPixel.eyeCells(eye, right: false), right = NotchMascotPixel.eyeCells(eye, right: true)
            mirrored = mirrored && Set(left.map { [NotchMascotPixel.grid - 1 - $0.x, $0.y] }) == Set(right.map { [$0.x, $0.y] })
            near = near && left.allSatisfy { abs($0.x - NotchMascotPixel.leftEye.x) <= NotchMascotPixel.eyeReach
                && abs($0.y - NotchMascotPixel.leftEye.y) <= NotchMascotPixel.eyeReach }
            let blink = NotchMascotPixel.blinkCells(eye, right: false)
            let bottom = left.map(\.y).max()
            blinks = blinks && !blink.isEmpty && blink.allSatisfy { $0.y == bottom }
        }
        suite.expect(mirrored, "the right eye is the left one in a mirror")
        suite.expect(near, "every eye stays within a few cells of its place")
        suite.expect(blinks, "a blink drops each eye to its bottom row, where it stands")
        suite.expect(!NotchMascotPixel.glintCells(.open, right: false).isEmpty
                     && NotchMascotPixel.glintCells(.heart, right: false).isEmpty,
                     "open eyes have a light in them; hearts and smiles do not")
        let cells = Set(eyes.map { NotchMascotPixel.eyeCells($0, right: false).map { [$0.x, $0.y] } })
        suite.expect(cells.count == eyes.count, "every eye is its own shape")
    }

    /// The size of a cell: whole device pixels where it can.
    private static func sizeContracts(_ suite: TestSuite) {
        suite.expect(NotchMascotPixel.crispCell(26.0 / 21, scale: 2) == 1 && NotchMascotPixel.crispCell(1.5, scale: 2) == 1.5
                     && NotchMascotPixel.crispCell(1.2, scale: 1) == 1,
                     "a cell takes whole device pixels when that keeps most of its size")
        suite.expect(abs(NotchMascotPixel.crispCell(16.0 / 21, scale: 2) - 16.0 / 21) < 1e-9
                     && NotchMascotPixel.sharpCell(16.0 / 21, scale: 2),
                     "a fraction of a pixel more stays, sharp, where whole pixels would make it much smaller")
        suite.expect(NotchMascotPixel.crispCell(0.4, scale: 2) == 0.4 && !NotchMascotPixel.sharpCell(0.4, scale: 2)
                     && NotchMascotPixel.crispCell(0, scale: 2) == 0,
                     "below a pixel a cell it is drawn smoothed, as large as asked")
        let steps = NotchMascotPixel.cellsDown(from: 1.3, scale: 2)
        suite.expect(steps.first == 1 && steps.contains(0.5) && zip(steps, steps.dropFirst()).allSatisfy { $0 > $1 }
                     && steps.last! > 0,
                     "stepping down it tries whole pixels first, then less, never the same size twice")
        suite.expect(NotchMascotSupport.faceSize(slot: 22, scale: 2) == 18 && NotchMascotSupport.faceSize(slot: 18, scale: 2) == 18
                     && NotchMascotSupport.faceSize(slot: 12, scale: 2) == 9,
                     "on its own it draws as large as whole pixels a cell allow, no larger than its slot")
    }

    /// The island's outline hanging from the top, as NotchShape draws it.
    private static func hangingOutline(width: CGFloat, height: CGFloat, fit: NotchShapeFit) -> CGPath {
        let shoulder = fit.shoulder(height: height, width: width)
        let rise = fit.rise(height: height)
        let bottom = min(fit.radius(height: height), height / 2, (width - shoulder * 2) / 2)
        let tangent: CGFloat = 0.55228475
        let path = CGMutablePath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: width, y: 0))
        path.addCurve(to: CGPoint(x: width - shoulder, y: rise), control1: CGPoint(x: width - shoulder * tangent, y: 0),
                      control2: CGPoint(x: width - shoulder, y: rise * (1 - tangent)))
        path.addLine(to: CGPoint(x: width - shoulder, y: height - bottom))
        path.addCurve(to: CGPoint(x: width - shoulder - bottom, y: height),
                      control1: CGPoint(x: width - shoulder, y: height - bottom * (1 - tangent)),
                      control2: CGPoint(x: width - shoulder - bottom * (1 - tangent), y: height))
        path.addLine(to: CGPoint(x: shoulder + bottom, y: height))
        path.addCurve(to: CGPoint(x: shoulder, y: height - bottom),
                      control1: CGPoint(x: shoulder + bottom * (1 - tangent), y: height),
                      control2: CGPoint(x: shoulder, y: height - bottom * (1 - tangent)))
        path.addLine(to: CGPoint(x: shoulder, y: rise))
        path.addCurve(to: .zero, control1: CGPoint(x: shoulder, y: rise * (1 - tangent)),
                      control2: CGPoint(x: shoulder * tangent, y: 0))
        path.closeSubpath()
        return path
    }

    /// Where every row it may draw in on `track` falls short of the room it
    /// keeps, at rest and as high as it hops: nothing two points from
    /// `outline`, from the camera with `overhang`, nor one from the
    /// screen's top when it hangs from it. Empty when it keeps clear.
    private static func crowding(_ track: NotchMascotTrack, outline: CGPath, overhang: CGFloat = 0,
                                 hangs: Bool) -> [String] {
        let cell = track.cell
        let reach = NotchMascotPixel.companionReach(signSide: track.signSide)
        let clear = NotchMascotPixel.outlineClear
        var problems: [String] = []
        for lift in [0, track.headroom] {
            let boxTop = track.baseline - lift - 9 * cell
            for (row, span) in reach.enumerated() {
                guard let span else { continue }
                let top = boxTop + CGFloat(row - NotchMascotPixel.frameCells) * cell
                let left = track.rest - 9 * cell + CGFloat(span.from - NotchMascotPixel.frameCells) * cell
                let right = track.rest - 9 * cell + CGFloat(span.to - NotchMascotPixel.frameCells) * cell
                // Every point as far from the row as it keeps clear, round its
                // corners too, a hair inside so a row exactly that far counts as clear.
                let above = (hangs ? NotchMascotPixel.edgeClear : clear) - 0.002, around = clear - 0.002
                let bottom = top + cell
                var points: [CGPoint] = []
                for step in 0...40 {
                    let share = CGFloat(step) / 40
                    let x = left + (right - left) * share, y = top + cell * share
                    points += [CGPoint(x: x, y: top - above), CGPoint(x: x, y: bottom + around),
                               CGPoint(x: left - around, y: y), CGPoint(x: right + around, y: y)]
                    let angle = share * .pi / 2
                    points += [CGPoint(x: left - around * cos(angle), y: top - above * sin(angle)),
                               CGPoint(x: right + around * cos(angle), y: top - above * sin(angle)),
                               CGPoint(x: left - around * cos(angle), y: bottom + around * sin(angle)),
                               CGPoint(x: right + around * cos(angle), y: bottom + around * sin(angle))]
                }
                if let outside = points.first(where: { !outline.contains($0) }) {
                    problems.append("row \(row) at \(outside) lifted \(lift)")
                }
                if let hidden = track.hidden, right + clear > hidden.lowerBound - overhang,
                   left - clear < hidden.upperBound + overhang {
                    problems.append("row \(row) by the camera lifted \(lift)")
                }
            }
        }
        return problems
    }

    /// Wherever the island lets it stand, nothing it draws comes near the
    /// island's outline, its camera or the screen's edge: at every notch
    /// height, camera and shape fit, capsule and scale, on either side, with
    /// its sign, as high as it hops.
    private static func clearanceContracts(_ suite: TestSuite) {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        var islands: [(String, NotchGeometry)] = []
        for top: CGFloat in [24, 25, 28, 32, 33, 37, 38, 43] {
            for camera: CGFloat in [150, 185, 220] {
                islands.append(("notch \(top)/\(camera)", NotchGeometry(screen: screen, safeAreaTop: top, cameraWidth: camera,
                                                                       menuBarHeight: top, compactSideRoom: 400)))
            }
        }
        for (width, height): (Double, Double) in [(-10, -6), (10, 6), (-10, 6), (10, -6)] {
            islands.append(("fit \(width)/\(height)", NotchGeometry(screen: screen, safeAreaTop: 32, cameraWidth: 185,
                                                                    menuBarHeight: 37, compactSideRoom: 400,
                                                                    cameraFit: NotchCameraFit(width: width, height: height),
                                                                    hideMenuBarGap: true, outline: height > 0)))
        }
        let wide = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        for scale: CGFloat in [1, 2] {
            for fit in [NotchShapeFit.standard, NotchShapeFit(roundness: 200, shoulderWidth: 300, shoulderHeight: 300),
                        NotchShapeFit(width: 200, height: 40, roundness: 150), NotchShapeFit(height: 20, roundness: 0),
                        NotchShapeFit(width: 100, height: 64, roundness: 200, shoulderWidth: 0, shoulderHeight: 0)] {
                islands.append(("drawn \(fit) at \(scale)x", NotchGeometry(screen: wide, safeAreaTop: 0, cameraWidth: 0,
                                                                            menuBarHeight: 24, compactSideRoom: 400,
                                                                            silhouette: .notch, shapeFit: fit, scale: scale)))
            }
        }
        var crowded: [String] = []
        var placed = 0
        for (name, geometry) in islands {
            for side in NotchMascotSide.allCases {
                let track = NotchMascotSupport.restingTrack(on: geometry, side: side)
                let outline = hangingOutline(width: track.width, height: geometry.stripHeight, fit: geometry.shapeFit)
                placed += 1
                crowded += crowding(track, outline: outline, overhang: geometry.cameraOverhang, hangs: true)
                    .prefix(2).map { "\(name) \(side): \($0)" }
                if track.signSide == 0 || track.cell < NotchMascotPixel.cellsDown(
                    from: min(geometry.stripHeight - 3, NotchMascotPixel.maxFigureHeight) / CGFloat(NotchMascotPixel.figureRows),
                    scale: geometry.scale)[0] - 1e-9 {
                    crowded.append("\(name) \(side): rests smaller than it stands, or without its sign")
                }
                // Over an activity's strip, in the wing it has there.
                for strip in [geometry.compactMusicGeometry, geometry.compactTimerGeometry(showsDownloads: false),
                              geometry.compactAgentGeometry(wing: 57)] {
                    let size = strip.compactActivitySize
                    guard let over = NotchMascotSupport.track(overActivity: strip, size: size, side: side) else { continue }
                    placed += 1
                    crowded += crowding(over, outline: hangingOutline(width: size.width, height: strip.stripHeight,
                                                                      fit: strip.shapeFit),
                                        overhang: strip.cameraOverhang, hangs: true)
                        .prefix(2).map { "\(name) \(side) over an activity: \($0)" }
                }
            }
            let wing = geometry.restingWingWidth
            if wing > NotchMascotSupport.minimumRestingWing {
                var narrower = geometry
                narrower.compactSideRoom = wing - 1
                let squeezed = NotchMascotSupport.restingTrack(on: narrower, side: .left)
                if squeezed.signSide != 0, squeezed.cell >= NotchMascotSupport.restingTrack(on: geometry, side: .left).cell {
                    crowded.append("\(name): its wing is wider than it needs")
                }
            }
        }
        for bar: CGFloat in [22, 24, 30, 37] {
            for scale: CGFloat in [1, 2] {
                for fit in [NotchCapsuleFit.zero, NotchCapsuleFit(width: 40, height: 4, drop: 0),
                            NotchCapsuleFit(width: -40, height: -4, drop: 0)] {
                    for shape in [NotchShapeFit.standard, NotchShapeFit(roundness: 40), NotchShapeFit(roundness: 200)] {
                        let geometry = NotchGeometry(screen: wide, safeAreaTop: 0, cameraWidth: 0, menuBarHeight: bar,
                                                     compactSideRoom: 400, silhouette: .capsule, capsuleFit: fit,
                                                     shapeFit: shape, scale: scale)
                        for width in [geometry.restingSize(showsContent: false).width, geometry.collapsed.width, 140] {
                            let track = NotchMascotSupport.restingTrack(on: geometry, capsuleWidth: width)
                            let outline = NotchLayout.capsulePath(in: CGRect(x: 0, y: 0, width: width, height: geometry.stripHeight),
                                                                  gap: geometry.floatingGap ?? 0,
                                                                  roundness: geometry.shapeFit.roundness)
                            placed += 1
                            crowded += crowding(track, outline: outline, hangs: false).prefix(2)
                                .map { "capsule \(bar) \(fit) \(shape.roundness) \(width) at \(scale)x: \($0)" }
                        }
                    }
                }
            }
        }
        suite.expect(placed > 300 && crowded.isEmpty,
                     "in \(placed) places nothing it draws comes near the outline, the camera or the screen's edge: "
                     + crowded.prefix(4).joined(separator: "; "))
        let notch = NotchGeometry(screen: screen, safeAreaTop: 32, cameraWidth: 185, menuBarHeight: 32, compactSideRoom: 400)
        suite.expect(notch.restingWingWidth == NotchMascotSupport.minimumRestingWing,
                     "beside a MacBook's camera the usual wing has room for it and its sign")
        let round = NotchGeometry(screen: wide, safeAreaTop: 0, cameraWidth: 0, menuBarHeight: 24, compactSideRoom: 400,
                                  silhouette: .notch, shapeFit: NotchShapeFit(roundness: 200, shoulderWidth: 300, shoulderHeight: 300))
        suite.expect(round.restingWingWidth > NotchMascotSupport.minimumRestingWing && round.restingWingWidth < 70,
                     "big ears and round corners open the wing wider, just enough for it and its sign")
        var crammed = round
        crammed.compactSideRoom = 46
        let squeezed = NotchMascotSupport.restingTrack(on: crammed)
        suite.expect(crammed.restingWingWidth == 46 && squeezed.cell > 0
                     && crowding(squeezed, outline: hangingOutline(width: squeezed.width, height: crammed.stripHeight,
                                                                   fit: crammed.shapeFit), hangs: true).isEmpty,
                     "menus that leave less room keep the wing to it, and it stands there smaller or without its sign")
        crammed.compactSideRoom = 30
        suite.expect(crammed.restingWingWidth == 0, "menus that leave no room for a wing leave none")
    }

    /// In a notice it stands in place of the symbol, its whole figure and its
    /// hops in the rows the strip leaves it.
    private static func noticeContracts(_ suite: TestSuite) {
        var inside = true, sharp = true
        for height in stride(from: CGFloat(20), through: 46, by: 1) {
            for scale: CGFloat in [1, 2] {
                let face = NotchMascotSupport.noticeFace(stripHeight: height, scale: scale)
                let cell = face.size / 18
                let middle = height / 2 + face.offset
                let top = middle + CGFloat(NotchMascotPixel.figureTopRow - 12) * cell
                let bottom = middle + CGFloat(NotchMascotPixel.figureEndRow - 12) * cell
                inside = inside && top - face.headroom >= NotchMascotPixel.edgeClear - 0.001
                    && bottom <= height - NotchMascotPixel.outlineClear + 0.001 && face.size <= NotchMascotSupport.noticeSize
                sharp = sharp && NotchMascotPixel.sharpCell(cell, scale: scale) == (height - 3 >= 21 / scale)
            }
            let rest = NotchMascotSupport.restingTrack(
                on: NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: height,
                                  cameraWidth: 185, menuBarHeight: height, compactSideRoom: 400), side: .left)
            let face = NotchMascotSupport.noticeFace(stripHeight: height, scale: 2)
            if face.size == rest.size {
                inside = inside && abs(height / 2 + face.offset - rest.baseline) < 0.001
            }
        }
        suite.expect(inside, "in a notice its figure and its hops stay in the rows the strip leaves it, level with where it rests")
        suite.expect(sharp, "its cells stay sharp in a notice wherever a pixel a cell fits")
        for bar: CGFloat in [22, 24, 30, 37] {
            let geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeAreaTop: 0, cameraWidth: 0,
                                         menuBarHeight: bar, silhouette: .capsule)
            let slot = min(NotchCapsuleLayout.symbolWidth, NotchCapsuleLayout.artworkSide(geometry))
            let face = NotchMascotSupport.capsuleNoticeFace(slot: slot, geometry: geometry)
            let cell = face.size / 18
            let middle = geometry.stripHeight / 2 + face.offset
            let gap = (geometry.stripHeight - geometry.stripBodyHeight) / 2
            suite.expect(middle + CGFloat(NotchMascotPixel.figureTopRow - 12) * cell - face.headroom
                         >= gap + NotchMascotPixel.outlineClear - 0.001
                         && middle + CGFloat(NotchMascotPixel.figureEndRow - 12) * cell
                         <= geometry.stripHeight - gap - NotchMascotPixel.outlineClear + 0.001,
                         "in a \(Int(bar))-point capsule's notice its figure and hops stay clear of its top and bottom")
        }
    }

    private static func strollContracts(_ suite: TestSuite) {
        let notch = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32)
        let capsule = NotchMascotSupport.track(stripWidth: 76, stripHeight: 24, wing: 0, cameraWidth: 0,
                                               floats: true, bodyHeight: 20)
        for (name, track) in [("notch", notch), ("capsule", capsule)] {
            for kind in [NotchMascotVisit.Kind.lap, .pass] {
                let path = NotchMascotMotion.path(for: kind, on: track)
                let label = "\(name) \(kind == .lap ? "lap" : "pass")"
                let counts = Set([path.keyTimes.count, path.x.count, path.lift.count, path.squash.count, path.gaze.count])
                suite.expect(counts.count == 1 && path.keyTimes.first == 0 && path.keyTimes.last == 1
                             && zip(path.keyTimes, path.keyTimes.dropFirst()).allSatisfy { $0 <= $1 },
                             "the \(label) is one even run of frames from start to end")
                suite.expect(path.duration == NotchMascotMotion.duration(of: kind) && path.duration <= 4
                             && path.greeting.lowerBound > 0 && path.greeting.upperBound < path.duration,
                             "the \(label) is short, with its hello inside it")
                suite.expect(path.lift.allSatisfy { $0 >= 0 && $0 <= track.size * 0.4 }
                             && path.squash.allSatisfy { abs($0) <= 0.15 },
                             "the \(label) hops stay low and its squashes small")
                suite.expect(path.lift.allSatisfy { figureTop(track, lift: $0) >= track.ceiling + 1 - 0.001 },
                             "the \(label) never hops into the island's top edge")
                if kind == .lap {
                    suite.expect(abs((path.x.first ?? 0) - track.rest) < 0.01 && abs((path.x.last ?? 0) - track.rest) < 0.01,
                                 "the \(label) leaves its resting place and comes back to it")
                    // Between two frames it never crosses the strip: a frame
                    // drawn in between would show it in the middle.
                    let crossings = zip(zip(path.x, path.x.dropFirst()), zip(path.keyTimes, path.keyTimes.dropFirst()))
                        .filter { abs($0.0.1 - $0.0.0) > track.width / 2 }
                    suite.expect(!crossings.isEmpty && crossings.allSatisfy { $0.1.0 == $0.1.1 },
                                 "the \(label) goes around off stage in no time, never seen on the way")
                } else {
                    suite.expect((path.x.first ?? 0) <= -track.size / 2 && (path.x.last ?? 0) >= track.width + track.size / 2,
                                 "the \(label) comes in at one end and leaves at the other")
                }
                // Wherever it stands still, it stands where it can be seen.
                if let hidden = track.hidden {
                    var stillInCamera = false
                    for index in 1..<path.x.count where path.x[index] == path.x[index - 1] {
                        let x = path.x[index]
                        if x > hidden.lowerBound + 1, x < hidden.upperBound - 1 { stillInCamera = true }
                    }
                    suite.expect(!stillInCamera, "the \(label) never stops behind the camera")
                }
                let hello = path.keyTimes.indices.filter {
                    let time = path.keyTimes[$0] * path.duration
                    return time >= path.greeting.lowerBound + 0.2 && time <= path.greeting.upperBound - 0.2
                }
                suite.expect(!hello.isEmpty && hello.allSatisfy { index in
                    let x = path.x[index]
                    let seen = x - track.size / 2 >= 0 && x + track.size / 2 <= track.width
                    guard let hidden = track.hidden else { return seen }
                    return seen && (x + track.size / 2 <= hidden.lowerBound || x - track.size / 2 >= hidden.upperBound)
                }, "the \(label) says hello where it can be seen")
            }
        }
    }

    private static func homecomingContracts(_ suite: TestSuite) {
        let notch = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32)
        let capsule = NotchMascotSupport.track(stripWidth: 76, stripHeight: 24, wing: 0, cameraWidth: 0,
                                               floats: true, bodyHeight: 20)
        for (name, track) in [("notch", notch), ("capsule", capsule)] {
            let path = NotchMascotMotion.path(for: .home, on: track)
            let counts = Set([path.keyTimes.count, path.x.count, path.lift.count, path.squash.count, path.gaze.count])
            suite.expect(counts.count == 1 && path.keyTimes.first == 0 && path.keyTimes.last == 1
                         && path.duration == NotchMascotMotion.homeDuration && path.duration < 0.8,
                         "coming home in a \(name) is one short run of frames")
            suite.expect(abs((path.x.last ?? 0) - track.rest) < 0.01 && path.lift.last == 0,
                         "coming home in a \(name) ends standing where it rests")
            suite.expect(path.greeting.lowerBound == 0 && path.greeting.upperBound < path.duration,
                         "it keeps the bar's face only until it lands")
            if let hidden = track.hidden {
                suite.expect((path.x.first ?? 0) - track.size / 2 > hidden.lowerBound
                             && path.x.allSatisfy { $0 >= track.rest - 0.01 },
                             "it comes out from behind the camera, never past its place")
            } else {
                suite.expect(path.x.allSatisfy { abs($0 - track.rest) < 0.01 },
                             "in a capsule it lands where it rests, the drop having risen there")
            }
        }
    }

    private static func farewellContracts(_ suite: TestSuite) {
        let left = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                            floats: false, bodyHeight: 32)
        let right = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32, side: .right)
        let capsule = NotchMascotSupport.track(stripWidth: 76, stripHeight: 24, wing: 0, cameraWidth: 0,
                                               floats: true, bodyHeight: 20)
        suite.expect(NotchMascotVisit.Kind.cameo(.groove, sign: nil).takesOnlyItsWing && NotchMascotVisit.Kind.countdown(5).takesOnlyItsWing
                     && NotchMascotVisit.Kind.retreat.takesOnlyItsWing && NotchMascotVisit.Kind.linger(.perk, sign: nil).takesOnlyItsWing
                     && NotchMascotVisit.Kind.cameo(.celebrate, sign: nil).takesOnlyItsWing
                     && !NotchMascotVisit.Kind.pass.takesOnlyItsWing,
                     "reacting or watching a countdown it takes only its wing, and only a stroll the whole strip")
        suite.expect(NotchMascotVisit.Kind.farewell.endsOutOfSight && !NotchMascotVisit.Kind.farewell.watchesTimer
                     && NotchMascotMotion.duration(of: .farewell) < 1,
                     "a farewell is over in under a second and ends out of sight")
        for (name, track) in [("left wing", left), ("right wing", right), ("capsule", capsule)] {
            let path = NotchMascotMotion.path(for: .farewell, on: track)
            let counts = Set([path.keyTimes.count, path.x.count, path.lift.count, path.squash.count, path.gaze.count])
            suite.expect(counts.count == 1 && path.keyTimes.first == 0 && path.keyTimes.last == 1
                         && zip(path.keyTimes, path.keyTimes.dropFirst()).allSatisfy { $0 <= $1 }
                         && path.greeting.lowerBound == 0 && path.greeting.upperBound > 0.3,
                         "saying goodbye in a \(name), it smiles at once in one even run of frames")
            suite.expect(abs((path.x.first ?? 0) - track.rest) < 0.01 && (path.lift.first ?? 1) == 0,
                         "in a \(name) it starts where it rests, so nothing jumps as it turns to go")
            suite.expect(path.lift.allSatisfy { figureTop(track, lift: $0) >= track.ceiling + 1 - 0.001 },
                         "saying goodbye in a \(name), it never hops into the island's top edge")
            if let hidden = track.hidden {
                let end = path.x.last ?? 0
                suite.expect(end - track.size / 2 >= hidden.lowerBound && end + track.size / 2 <= hidden.upperBound,
                             "in a \(name) it ends behind the camera, before the wings fold")
            } else {
                suite.expect((path.x.last ?? 0) >= track.width + track.size / 2,
                             "in a capsule it walks out past the far end")
            }
        }
    }

    /// Hiding when idle: chosen, it goes into the island a quiet while after
    /// it last did anything, with a yawn where it rests, and still comes out
    /// to visit and to react.
    private static func hidingContracts(_ suite: TestSuite) {
        let domain = "com.openbar.tests.notch-mascot-hiding"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        for (key, value) in Defaults.registeredDefaults where key.hasPrefix("notch") { defaults.set(value, forKey: key) }
        for (key, value) in AppFeature.availabilityDefaults { defaults.set(value, forKey: key) }
        defaults.set(true, forKey: AppFeature.notch.availabilityKey)
        defaults.set(true, forKey: AppFeature.notchMascot.availabilityKey)
        defaults.set(true, forKey: DefaultsKey.notchEnabled)
        defaults.set(true, forKey: DefaultsKey.notchMascotEnabled)
        defaults.removeObject(forKey: DefaultsKey.notchMascotHidesWhenIdle)
        let hidingDefault = [DefaultsKey.notchMascotHidesWhenIdle: Defaults.registeredDefaults[DefaultsKey.notchMascotHidesWhenIdle]!]
        defaults.register(defaults: hidingDefault)
        suite.expect(NotchMascotSupport.hidesWhenIdle(in: defaults),
                     "the companion hides when idle by default")
        defaults.set(false, forKey: DefaultsKey.notchMascotHidesWhenIdle)
        defaults.register(defaults: hidingDefault)
        suite.expect(!NotchMascotSupport.hidesWhenIdle(in: defaults),
                     "a saved choice to stay visible survives registration of the enabled default")
        defaults.set(true, forKey: DefaultsKey.notchMascotHidesWhenIdle)
        suite.expect(NotchMascotSupport.hidesWhenIdle(in: defaults) && NotchMascotSupport.visits(in: defaults)
                     && NotchMascotSupport.reacts(in: defaults),
                     "hiding when idle, it still visits and reacts")
        defaults.set(false, forKey: DefaultsKey.notchMascotEnabled)
        suite.expect(!NotchMascotSupport.hidesWhenIdle(in: defaults), "switched off, it has nothing to hide from")

        let away = NotchMascotSupport.hideAway
        suite.expect(away.endsOutOfSight && away.reaction == .yawn && NotchMascotMotion.duration(of: away) < 2.5,
                     "it goes into the island with a yawn, out of sight within a couple of seconds")
        let left = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                            floats: false, bodyHeight: 32)
        let right = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32, side: .right)
        let capsule = NotchMascotSupport.track(stripWidth: 76, stripHeight: 24, wing: 0, cameraWidth: 0,
                                               floats: true, bodyHeight: 20)
        for (name, track) in [("left wing", left), ("right wing", right), ("capsule", capsule)] {
            let path = NotchMascotMotion.path(for: away, on: track)
            suite.expect(abs((path.x.first ?? 0) - track.rest) < 0.01 && (path.lift.first ?? 1) == 0,
                         "hiding from a \(name), it yawns where it rests, so nothing jumps as it starts")
            if let hidden = track.hidden {
                let end = path.x.last ?? 0
                suite.expect(end - track.size / 2 >= hidden.lowerBound && end + track.size / 2 <= hidden.upperBound,
                             "hiding from a \(name), it ends behind the camera before the wings fold")
            } else {
                suite.expect((path.x.last ?? 0) >= track.width + track.size / 2,
                             "hiding from a capsule, it walks out past the far end before the capsule shrinks")
            }
        }
        // Late at night its eyes grow heavy after its fewest blinks, each
        // at least the shortest wait apart.
        let doze = Double(NotchMascotSupport.blinksBeforeSleep(hour: 23))
            * NotchMascotSupport.blinkInterval(lowPower: false).lowerBound
        suite.expect(NotchMascotSupport.hideDelay < doze && NotchMascotSupport.hideRetry < NotchMascotSupport.hideDelay,
                     "it hides before it could doze off where it rests, even late at night")
    }

    private static func lingerContracts(_ suite: TestSuite) {
        let right = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32, side: .right)
        let capsule = NotchMascotSupport.track(stripWidth: 76, stripHeight: 24, wing: 0, cameraWidth: 0,
                                               floats: true, bodyHeight: 20)
        suite.expect(NotchMascotVisit.Kind.linger(.ready, sign: nil).endsOutOfSight
                     && NotchMascotVisit.Kind.linger(.ready, sign: nil).reaction == .ready
                     && NotchMascotVisit.Kind.cameo(.love, sign: nil).reaction == .love && NotchMascotVisit.Kind.lap.reaction == nil
                     && NotchMascotMotion.duration(of: .linger(.ready, sign: nil))
                        == NotchMascotMotion.duration(of: .cameo(.ready, sign: nil)) - NotchMascotMotion.cameoArrival,
                     "lingering it skips the way out from behind the camera and keeps the rest of a cameo")
        for (name, track) in [("right wing", right), ("capsule", capsule)] {
            let path = NotchMascotMotion.path(for: .linger(.ready, sign: nil), on: track)
            let hold = NotchMascotMotion.cameoHold(.ready)
            let held = path.keyTimes.indices.filter { path.keyTimes[$0] * path.duration <= hold }
            suite.expect(!held.isEmpty && held.allSatisfy { abs(path.x[$0] - track.rest) < 0.01 && path.lift[$0] == 0 },
                         "lingering in a \(name), it stays where it rested for its whole reaction")
            if let hidden = track.hidden {
                let end = path.x.last ?? 0
                suite.expect(end - track.size / 2 >= hidden.lowerBound && end + track.size / 2 <= hidden.upperBound,
                             "lingering in a \(name), it ends behind the camera")
            } else {
                suite.expect((path.x.last ?? 0) >= track.width + track.size / 2, "lingering in a capsule, it leaves at the far end")
            }
        }
        // What a reaction covered comes back as it sets off home beside a
        // camera, which hides it before it is halfway there, and a quarter of
        // the way out of a capsule, which it walks out of past the end.
        for kind in [NotchMascotVisit.Kind.cameo(.love, sign: nil), .linger(.perk, sign: nil), .cameo(.groove, sign: nil), .linger(.groove, sign: nil)] {
            let duration = NotchMascotMotion.duration(of: kind)
            let camera = NotchMascotMotion.handBack(of: kind, floats: false) ?? 0
            let capsule = NotchMascotMotion.handBack(of: kind, floats: true) ?? 0
            suite.expect(abs(camera - (duration - NotchMascotMotion.cameoExit)) < 1e-9
                         && abs(capsule - (duration - NotchMascotMotion.cameoExit * 3 / 4)) < 1e-9,
                         "\(kind) hands back what it covered as it sets off home beside a camera, soon after in a capsule")
            let path = NotchMascotMotion.path(for: kind, on: right)
            let before = path.keyTimes.indices.filter { path.keyTimes[$0] * path.duration <= camera - 0.01 }
            suite.expect(!before.isEmpty && abs(path.x[before.last!] - right.rest) < 0.01,
                         "\(kind) still stands where it reacted when the strip starts back")
        }
        suite.expect(NotchMascotMotion.handBack(of: .lap, floats: false) == nil
                     && NotchMascotMotion.handBack(of: .countdown(5), floats: false) == nil,
                     "a visit that comes out for no reaction hands nothing back on its own")
    }

    private static func arriveContracts(_ suite: TestSuite) {
        let left = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                            floats: false, bodyHeight: 32)
        let capsule = NotchMascotSupport.track(stripWidth: 76, stripHeight: 24, wing: 0, cameraWidth: 0,
                                               floats: true, bodyHeight: 20)
        suite.expect(NotchMascotMotion.path(for: .arrive, on: left) == NotchMascotMotion.path(for: .home, on: left)
                     && !NotchMascotVisit.Kind.arrive.endsOutOfSight,
                     "switched on beside a camera, it comes out from behind it as it does back from the bar")
        let path = NotchMascotMotion.path(for: .arrive, on: capsule)
        suite.expect((path.x.first ?? 0) <= -capsule.size / 2 && abs((path.x.last ?? 0) - capsule.rest) < 0.01
                     && path.greeting.lowerBound == 0,
                     "switched on in a capsule, it hops in at the near end instead of appearing in its middle")
        suite.expect(path.lift.allSatisfy { figureTop(capsule, lift: $0) >= capsule.ceiling + 1 - 0.001 },
                     "hopping into a capsule, it never touches the capsule's top")
    }

    private static func crossContracts(_ suite: TestSuite) {
        let left = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                            floats: false, bodyHeight: 32)
        let right = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32, side: .right)
        suite.expect(!NotchMascotVisit.Kind.cross.endsOutOfSight && NotchMascotMotion.duration(of: .cross) < 1.6,
                     "crossing to the camera's other side ends where it rests, in well under two seconds")
        for (name, track, from) in [("to the left", left, right.rest), ("to the right", right, left.rest)] {
            let path = NotchMascotMotion.path(for: .cross, on: track)
            let counts = Set([path.keyTimes.count, path.x.count, path.lift.count, path.squash.count, path.gaze.count])
            suite.expect(counts.count == 1 && path.keyTimes.first == 0 && path.keyTimes.last == 1
                         && zip(path.keyTimes, path.keyTimes.dropFirst()).allSatisfy { $0 <= $1 },
                         "crossing \(name), it is one even run of frames")
            suite.expect(abs((path.x.first ?? 0) - from) < 0.01 && abs((path.x.last ?? 0) - track.rest) < 0.01,
                         "crossing \(name), it leaves from where it rested and lands where it now rests, with no jump")
            if let hidden = track.hidden {
                let behind = path.x.contains { $0 - track.size / 2 >= hidden.lowerBound && $0 + track.size / 2 <= hidden.upperBound }
                suite.expect(behind, "crossing \(name), it passes behind the camera")
            }
            suite.expect(path.lift.allSatisfy { figureTop(track, lift: $0) >= track.ceiling + 1 - 0.001 },
                         "crossing \(name), it never hops into the island's top edge")
        }
    }

    private static func previewContracts(_ suite: TestSuite) {
        let track = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32, side: .right)
        let big = track.scaled(by: 1.5)
        suite.expect(big.width == track.width * 1.5 && big.size == track.size * 1.5 && big.rest == track.rest * 1.5
                     && big.baseline == track.baseline * 1.5 && big.mirrored == track.mirrored
                     && big.hidden.map { $0.lowerBound == (track.hidden?.lowerBound ?? 0) * 1.5 } == true
                     && abs(big.hop(0.22) - track.hop(0.22) * 1.5) < 0.001
                     && abs(big.hop(0.9) - track.hop(0.9) * 1.5) < 0.001,
                     "the Settings preview's island is the real one scaled, hops and all")
        let lap = NotchMascotMotion.path(for: .lap, on: track), bigLap = NotchMascotMotion.path(for: .lap, on: big)
        suite.expect(zip(lap.x, bigLap.x).allSatisfy { abs($0 * 1.5 - $1) < 0.001 }
                     && zip(lap.lift, bigLap.lift).allSatisfy { abs($0 * 1.5 - $1) < 0.001 }
                     && lap.keyTimes == bigLap.keyTimes,
                     "a visit in the preview walks the same way as in the island, only bigger")
        let beats = NotchMascotMoment.allCases.dropFirst().map { [$0.reaction, $0.followUp].compactMap { $0?.rawValue } }
        suite.expect(NotchMascotMoment.allCases.first == .visit && NotchMascotMoment.visit.reaction == nil
                     && NotchMascotMoment.allCases.dropFirst().allSatisfy { $0.reaction != nil }
                     && Set(beats).count == beats.count,
                     "the preview acts out a visit and moments that each play something of their own")
        suite.expect(NotchMascotMoment.agents.reaction == .ready && NotchMascotMoment.agents.followUp == .celebrate
                     && NotchMascotMoment.allCases.filter { $0.followUp != nil } == [.agents],
                     "an AI agent's moment gets to work, then celebrates, and only it plays two beats")
        suite.expect(Set(NotchMascotMoment.allCases.compactMap(\.reaction)) == Set(NotchMascotReaction.allCases)
                     && NotchMascotMoment.eventStarts.reaction == .bounce && NotchMascotMoment.lowBattery.reaction == .yawn,
                     "every reaction has a moment to try, an event beginning bounces and a low battery yawns")
        for language in AppLanguage.allCases {
            let text = FeatureStrings.notchMascot(language)
            let names = NotchMascotMoment.allCases.map { text.moment($0, language: language) }
            suite.expect(names.allSatisfy { !$0.isEmpty } && Set(names).count == names.count
                         && !text.searchKeywords.contains(where: \.isEmpty),
                         "\(language.rawValue) names every moment once, and words for search")
        }
    }

    private static func cameoContracts(_ suite: TestSuite) {
        let left = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                            floats: false, bodyHeight: 32)
        let right = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32, side: .right)
        let capsule = NotchMascotSupport.track(stripWidth: 76, stripHeight: 24, wing: 0, cameraWidth: 0,
                                               floats: true, bodyHeight: 20)
        suite.expect(NotchMascotVisit.Kind.pass.endsOutOfSight && NotchMascotVisit.Kind.cameo(.love, sign: nil).endsOutOfSight
                     && !NotchMascotVisit.Kind.lap.endsOutOfSight && !NotchMascotVisit.Kind.home.endsOutOfSight,
                     "only a pass and a cameo end out of sight, so only they cross an activity's strip")
        for reaction in NotchMascotReaction.allCases {
            let kind = NotchMascotVisit.Kind.cameo(reaction, sign: reaction.sign)
            suite.expect(NotchMascotMotion.cameoHold(reaction) > reaction.length
                         && NotchMascotMotion.duration(of: kind) <= 3,
                         "coming out for \(reaction.rawValue), it stays for all of it and is soon gone")
            for (name, track) in [("left wing", left), ("right wing", right), ("capsule", capsule)] {
                let path = NotchMascotMotion.path(for: kind, on: track)
                let counts = Set([path.keyTimes.count, path.x.count, path.lift.count, path.squash.count, path.gaze.count])
                suite.expect(counts.count == 1 && path.keyTimes.first == 0 && path.keyTimes.last == 1
                             && zip(path.keyTimes, path.keyTimes.dropFirst()).allSatisfy { $0 <= $1 }
                             && path.duration == NotchMascotMotion.duration(of: kind)
                             && path.greeting.upperBound == path.greeting.lowerBound,
                             "out for \(reaction.rawValue) in a \(name), it is one even run of frames with no hello of its own")
                let landed = path.keyTimes.indices.filter {
                    let time = path.keyTimes[$0] * path.duration
                    return time >= NotchMascotMotion.cameoArrival
                        && time <= NotchMascotMotion.cameoArrival + reaction.length
                }
                suite.expect(!landed.isEmpty && landed.allSatisfy { abs(path.x[$0] - track.rest) < 0.01 && path.lift[$0] == 0 },
                             "in a \(name) it plays its \(reaction.rawValue) standing where it would rest")
                suite.expect(path.lift.allSatisfy { figureTop(track, lift: $0) >= track.ceiling + 1 - 0.001 },
                             "out for \(reaction.rawValue) in a \(name), it never hops into the island's top edge")
                if let hidden = track.hidden {
                    func behind(_ x: CGFloat) -> Bool {
                        x - track.size / 2 >= hidden.lowerBound && x + track.size / 2 <= hidden.upperBound
                    }
                    let start = path.x.first ?? 0
                    suite.expect(behind(start) && behind(path.x.last ?? 0)
                                 && path.x.allSatisfy { $0 >= min(start, track.rest) - 0.01 && $0 <= max(start, track.rest) + 0.01 },
                                 "in a \(name) it comes from behind the camera, goes no further than its place and goes back")
                } else {
                    suite.expect((path.x.first ?? 0) <= -track.size / 2 && (path.x.last ?? 0) >= track.width + track.size / 2,
                                 "in a capsule it comes in at one end for \(reaction.rawValue) and leaves at the other")
                }
            }
        }
    }

    private static func countdownContracts(_ suite: TestSuite) {
        let left = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                            floats: false, bodyHeight: 32)
        let right = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32, side: .right)
        guard let hidden = left.hidden else { return suite.expect(false, "a notch track has a camera") }
        let behind = { (x: CGFloat) in x - left.size / 2 >= hidden.lowerBound && x + left.size / 2 <= hidden.upperBound }
        suite.expect(NotchMascotVisit.Kind.countdown(5).endsOutOfSight && NotchMascotVisit.Kind.retreat.endsOutOfSight
                     && NotchMascotVisit.Kind.countdown(5).watchesTimer && NotchMascotVisit.Kind.retreat.watchesTimer
                     && !NotchMascotVisit.Kind.cameo(.perk, sign: nil).watchesTimer,
                     "watching a countdown, and going back from it, end out of sight over the timer's mark alone")
        for total in [5.0, 4.6] {
            let kind = NotchMascotVisit.Kind.countdown(total)
            let path = NotchMascotMotion.path(for: kind, on: left)
            let duration = NotchMascotMotion.duration(of: kind)
            let time = { (index: Int) in path.keyTimes[index] * duration }
            suite.expect(path.duration == duration && duration == total + NotchMascotMotion.countdownLinger
                         + NotchMascotMotion.cameoExit
                         && behind(path.x.first ?? 0) && behind(path.x.last ?? 0),
                         "a countdown of \(total) seconds is watched from behind the camera and back, past its end")
            suite.expect(path.x.allSatisfy { $0 >= left.rest - 0.01 && $0 <= (path.x.first ?? 0) + 0.01 },
                         "it watches from the camera's left, over the timer's mark, and goes no further")
            let watching = path.keyTimes.indices.filter {
                time($0) >= NotchMascotMotion.cameoArrival && time($0) <= total
            }
            suite.expect(!watching.isEmpty && watching.allSatisfy { abs(path.x[$0] - left.rest) < 0.01 && path.gaze[$0] > 0.05 },
                         "it stands where it rests, its eyes on the reading, until the countdown runs out")
            let ticks = stride(from: total.rounded(.up) - 1, through: 1, by: -1).map { total - $0 }
                .filter { $0 > NotchMascotMotion.cameoArrival + 0.25 }
            let hopsAtTicks = ticks.allSatisfy { tick in
                path.keyTimes.indices.contains { abs(time($0) - tick) < 0.04 && path.lift[$0] > 0.5 }
            }
            let stillBetween = ticks.dropLast().allSatisfy { tick in
                path.keyTimes.indices.contains { abs(time($0) - (tick + 0.5)) < 0.04 && path.lift[$0] == 0 }
            }
            suite.expect(!ticks.isEmpty && hopsAtTicks && stillBetween,
                         "with \(total) seconds left it hops as each second goes and keeps still between them")
        }
        let mirrored = NotchMascotMotion.path(for: .countdown(5), on: right)
        suite.expect(mirrored.x == NotchMascotMotion.path(for: .countdown(5), on: left).x,
                     "resting on the right, it still watches from the left, where the timer's mark is")
        let retreat = NotchMascotMotion.path(for: .retreat, on: right)
        suite.expect(abs((retreat.x.first ?? 0) - left.rest) < 0.01 && behind(retreat.x.last ?? 0)
                     && retreat.duration == NotchMascotMotion.duration(of: .retreat),
                     "a paused countdown sends it from where it watched back behind the camera")
    }

    private static func activityTrackContracts(_ suite: TestSuite) {
        let roomy = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 32,
                                  cameraWidth: 185, layout: .spacious, compactSideRoom: 300)
        let agents = roomy.compactAgentGeometry(wing: 57.2)
        let wing = agents.compactActivityWingWidth
        let left = NotchMascotSupport.track(overActivity: agents, size: agents.compactActivitySize)
        let right = NotchMascotSupport.track(overActivity: agents, size: agents.compactActivitySize, side: .right)
        suite.expect(left.map {
            $0.width == agents.compactActivitySize.width && $0.hidden == wing...(wing + 185)
                && $0.rest - $0.size / 2 >= 2 && $0.rest + $0.size / 2 <= wing - 2
        } == true, "over an activity's strip it comes out whole in the wing on its side of the camera")
        suite.expect(right.map { $0.mirrored && $0.rest - $0.size / 2 >= wing + 185 + 2 && $0.rest + $0.size / 2 <= $0.width }
                     == true, "on the right it comes out in the right wing")
        var crowded = roomy
        crowded.compactSideRoom = 30
        let cutout = crowded.compactAgentGeometry(wing: 57)
        suite.expect(NotchMascotSupport.track(overActivity: cutout, size: cutout.compactActivitySize) == nil,
                     "a strip that keeps to the cutout has no wing for it, so it stays behind the camera")
        let capsule = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeAreaTop: 0,
                                    cameraWidth: 0, silhouette: .capsule)
        let through = NotchMascotSupport.track(overActivity: capsule,
                                               size: CGSize(width: 140, height: capsule.stripHeight))
        suite.expect(capsule.floats && through?.hidden == nil && through?.mirrored == false
                     && through.map { abs($0.rest - NotchMascotPixel.boxMiddle(forFigureAt: 70, cell: $0.cell)) < 0.01 } == true,
                     "over a capsule's activity its figure comes out in the middle")
    }

    private static func reactionContracts(_ suite: TestSuite) {
        var gate = NotchMascotReactionGate()
        suite.expect(gate.admits(.celebrate, at: 100), "the first reaction plays")
        suite.expect(!gate.admits(.love, at: 100 + NotchMascotReactionGate.spacing / 2),
                     "a second one right after waits its turn and is let go")
        suite.expect(gate.admits(.love, at: 100 + NotchMascotReactionGate.spacing + 0.1),
                     "a different one plays once a moment has passed")
        let lovedAt = 100 + NotchMascotReactionGate.spacing + 0.1
        suite.expect(!gate.admits(.love, at: lovedAt + NotchMascotReactionGate.spacing + 1),
                     "the same one never plays twice in a row")
        suite.expect(gate.admits(.love, at: lovedAt + NotchMascotReactionGate.repeatInterval + 0.1),
                     "the same one can come back after a while")
        suite.expect(NotchMascotReactionGate.patience <= 10 && NotchMascotReactionGate.spacing >= 1,
                     "a reaction it cannot show soon is dropped, never saved for later")
        suite.expect(NotchMascotMood.alert.expression.left == .wide && NotchMascotMood.alert.expression.blinks
                     && NotchMascotMood.alert.expression.gaze == .zero,
                     "wide awake keeps its eyes open and blinking, looking ahead")
    }

    private static func sideContracts(_ suite: TestSuite) {
        let left = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                            floats: false, bodyHeight: 32)
        let right = NotchMascotSupport.track(stripWidth: 268, stripHeight: 32, wing: 44, cameraWidth: 180,
                                             floats: false, bodyHeight: 32, side: .right)
        suite.expect(right.mirrored && right.hidden == left.hidden && right.cell == left.cell
                     && right.rest - right.size / 2 >= 224 + 2 && right.rest + right.size / 2 <= 268
                     && abs(left.mirror(left.rest) - right.rest) <= 2 * left.cell,
                     "on the right it rests whole inside the right wing, about as far from the camera as on the left")
        suite.expect(left.other.map { abs($0.rest - right.rest) < 0.001 && $0.signSide == 1 } == true
                     && right.other.map { abs($0.rest - left.rest) < 0.001 && $0.signSide == -1 } == true
                     && abs(right.leftSide.rest - left.rest) < 0.001 && right.leftSide.signSide == -1,
                     "each side knows where it would stand on the other, as the island places it there")
        let capsule = NotchMascotSupport.track(stripWidth: 76, stripHeight: 24, wing: 0, cameraWidth: 0,
                                               floats: true, bodyHeight: 20, side: .right)
        suite.expect(!capsule.mirrored && abs(capsule.rest - NotchMascotPixel.boxMiddle(forFigureAt: 38, cell: capsule.cell)) < 0.01,
                     "a capsule keeps its figure in the middle on either side")
        for kind in [NotchMascotVisit.Kind.lap, .pass, .home, .cameo(.love, sign: nil)] {
            let plain = NotchMascotMotion.path(for: kind, on: left)
            let mirrored = NotchMascotMotion.path(for: kind, on: right)
            // Its figure seen in a mirror: its square a cell over, as the
            // figure stands half a cell left of its middle, and each wing's
            // own resting place at the ends.
            suite.expect(mirrored.keyTimes == plain.keyTimes && mirrored.lift == plain.lift
                         && zip(mirrored.x, plain.x).allSatisfy { abs($0 - left.mirror($1)) <= 2 * left.cell + 0.01 }
                         && zip(mirrored.gaze, plain.gaze).allSatisfy { abs($0 + $1) < 0.0001 },
                         "on the right every stroll is the left one in a mirror")
        }
        let lap = NotchMascotMotion.path(for: .lap, on: right)
        suite.expect(abs((lap.x.first ?? 0) - right.rest) < 0.01 && abs((lap.x.last ?? 0) - right.rest) < 0.01,
                     "on the right a lap leaves its place and comes back to it")
    }

    private static func commandBarContracts(_ suite: TestSuite) {
        suite.expect(NotchMascotSupport.commandBarMood(query: " ", hasResults: false, searching: true) == .idle,
                     "an empty field leaves the face at rest")
        suite.expect(NotchMascotSupport.commandBarMood(query: "fire", hasResults: false, searching: true) == .thinking,
                     "it thinks while answers load")
        suite.expect(NotchMascotSupport.commandBarMood(query: "fire", hasResults: true, searching: false) == .idle
                     && NotchMascotSupport.commandBarMood(query: "qzx", hasResults: false, searching: false) == .confused,
                     "it looks at the results, and looks lost when nothing matches")
        suite.expect(NotchMascotSupport.celebrates(from: .thinking, to: .idle, query: "fire", hasResults: true)
                     && NotchMascotSupport.celebrates(from: .confused, to: .idle, query: "fire", hasResults: true),
                     "it celebrates results that arrive after waiting, or after nothing matched")
        suite.expect(!NotchMascotSupport.celebrates(from: .idle, to: .idle, query: "f", hasResults: true)
                     && !NotchMascotSupport.celebrates(from: .confused, to: .idle, query: " ", hasResults: false)
                     && !NotchMascotSupport.celebrates(from: .thinking, to: .confused, query: "fire", hasResults: false),
                     "the first letters finding something is no party, nor is clearing the field or finding nothing")
        suite.expect(NotchMascotSupport.readingGaze(for: "") == nil,
                     "an empty field leaves the eyes ahead")
        let short = NotchMascotSupport.readingGaze(for: "f"), long = NotchMascotSupport.readingGaze(for: String(repeating: "f", count: 60))
        suite.expect((short?.x ?? 0) >= 0.06 && (long?.x ?? 0) > (short?.x ?? 0) && (long?.x ?? 1) <= 0.12,
                     "its eyes go along the text beside it, further as it grows, and stay on its face")
        let ahead = NotchMascotSupport.pointerGaze(from: CGPoint(x: 26, y: 16), to: CGPoint(x: 26, y: 16), size: 20)
        let right = NotchMascotSupport.pointerGaze(from: CGPoint(x: 26, y: 16), to: CGPoint(x: 400, y: 16), size: 20)
        let left = NotchMascotSupport.pointerGaze(from: CGPoint(x: 26, y: 16), to: CGPoint(x: 0, y: 30), size: 20)
        suite.expect(ahead == .zero && right.x > 0 && abs(right.x) <= 0.08 && left.x < 0 && left.y > 0 && abs(left.y) <= 0.05,
                     "its eyes turn toward the pointer, within its face")
    }

    private static func dropletContracts(_ suite: TestSuite) {
        let edge = CommandBarDropletMotion.rootDepth
        let field = CGRect(x: 28, y: edge + CommandBarDropletMotion.landingGap, width: 560, height: 50)
        let icon = CGPoint(x: field.minX + 27, y: field.midY)
        let centerX: CGFloat = 308
        let drop = CommandBarDropletMotion.drop(edge: edge, centerX: centerX, field: field, icon: icon)
        let structure = elements(CommandBarDropletMotion.neckPath(drop.frames[0], edge: edge, centerX: centerX))
        suite.expect(drop.frames.count == drop.keyTimes.count && drop.keyTimes.first == 0 && drop.keyTimes.last == 1
                     && zip(drop.keyTimes, drop.keyTimes.dropFirst()).allSatisfy { $0 < $1 }
                     && drop.frames.allSatisfy { elements(CommandBarDropletMotion.neckPath($0, edge: edge, centerX: centerX)) == structure },
                     "the drop is one run of frames whose neck keeps its curves, so each turns into the next")
        let first = drop.frames[0], last = drop.frames[drop.frames.count - 1]
        suite.expect(first.bead.midY < edge + 2 && first.bead.midX == centerX && first.mascotScale < 1,
                     "the drop starts in the island's edge, with the companion small inside")
        suite.expect(last.bead == field && last.mascot == icon && last.mascotScale == 1 && last.neckRoot == 0
                     && last.neckEnd <= edge,
                     "it ends as the bar's field, with the companion in the icon's place and no neck left")
        suite.expect(drop.duration > 0.4 && drop.duration < 0.9 && drop.landing > 0.15 && drop.landing < drop.reveal
                     && drop.reveal <= drop.duration && drop.reveal < 0.7,
                     "it falls and opens quickly, landing first, and the bar takes over before the swing ends")
        let revealed = drop.frames[min(drop.frames.count - 1,
                                       Int((drop.reveal / drop.duration * Double(drop.frames.count - 1)).rounded(.up)))]
        suite.expect(abs(revealed.bead.width - field.width) <= 2.5 && abs(revealed.bead.height - field.height) <= 1.5,
                     "when the bar takes over, the drop already has its size within a couple of points")
        suite.expect(drop.frames.allSatisfy { $0.bead.maxY <= field.maxY + 12 && $0.bead.minX >= field.minX - 12
                                               && $0.bead.maxX <= field.maxX + 12 },
                     "its spring opens it around the field, never far past it")
        let pinched = drop.frames.firstIndex { $0.neckEnd < $0.bead.minY - 0.5 } ?? drop.frames.count
        suite.expect(pinched < drop.frames.count
                     && drop.frames[pinched...].allSatisfy { $0.neckEnd < $0.bead.minY - 0.5 }
                     && zip(drop.frames[pinched...], drop.frames[pinched...].dropFirst()).allSatisfy { $0.neckEnd >= $1.neckEnd },
                     "the neck lets go once and draws back into the island")
        suite.expect(drop.frames[pinched...].allSatisfy { $0.neckEnd - edge < 1 || $0.neckTip > 0.2 },
                     "what is left of the neck ends round, never in a point")
        // Typed into as it falls, the rest of the fall plays under the bar
        // within a moment. Closed as it falls, it rises back the way it came,
        // ending inside the island.
        let midway = drop.frameIndex(at: drop.landing / 2)
        let rest = drop.remainder(from: midway, within: CommandBarDropletMotion.hurriedReveal)
        func steady(_ motion: CommandBarDropletMotion) -> Bool {
            motion.frames.count == motion.keyTimes.count && motion.keyTimes.first == 0 && motion.keyTimes.last == 1
                && zip(motion.keyTimes, motion.keyTimes.dropFirst()).allSatisfy { $0 < $1 }
        }
        suite.expect(midway > 0 && midway < drop.frames.count - 1 && steady(rest)
                     && rest.frames.first == drop.frames[midway] && rest.frames.last == drop.frames.last
                     && rest.duration > 0 && rest.duration <= CommandBarDropletMotion.hurriedReveal
                     && CommandBarDropletMotion.hurriedReveal >= 0.08 && CommandBarDropletMotion.hurriedReveal <= 0.15,
                     "typing as the drop falls finishes the fall into the field within a quick motion")
        let rise = drop.rewound(from: midway, within: CommandBarDropletMotion.rewindLength)
        suite.expect(steady(rise) && rise.frames.first == drop.frames[midway] && rise.frames.last == drop.frames[0]
                     && rise.duration > 0 && rise.duration <= CommandBarDropletMotion.rewindLength
                     && rise.duration <= drop.landing / 2 + 0.001,
                     "a drop closed as it falls rises back the way it came, never slower than it fell")
        suite.expect(drop.rewound(from: 0, within: 0.2).duration == 0
                     && drop.remainder(from: drop.frames.count - 1, within: 0.12).duration == 0
                     && drop.frameIndex(at: -1) == 0 && drop.frameIndex(at: drop.duration + 1) == drop.frames.count - 1
                     && CommandBarDropletMotion().rewound(from: 3, within: 0.2).frames.isEmpty,
                     "a drop closed or typed into at either end has nothing left to play")

        let bar = CGRect(x: field.minX, y: field.minY, width: field.width, height: 380)
        let back = CommandBarDropletMotion.retract(edge: edge, centerX: centerX, bar: bar, field: field, icon: icon)
        let start = back.frames[0], end = back.frames[back.frames.count - 1]
        suite.expect(back.frames.count == back.keyTimes.count && start.bead == bar && start.mascot == icon
                     && start.mascotScale == 1 && back.duration < 0.8,
                     "the way back starts as the whole bar, its companion in the icon's place")
        suite.expect(end.bead.midY < edge && end.mascotScale == CommandBarDropletMotion.ridingScale
                     && back.frames.allSatisfy { elements(CommandBarDropletMotion.neckPath($0, edge: edge, centerX: centerX)) == structure },
                     "and ends risen into the island, the companion small inside the drop")
        let side = CommandBarDropletMotion.beadSide
        suite.expect(back.frames.allSatisfy { frame in
            let gap = frame.bead.minY - edge
            let length = frame.neckEnd - edge
            // Apart, the island only bulges toward the drop. Joined, the
            // neck is wide where it meets it.
            return length <= side * 0.3 + 0.5 || gap <= side * 0.3 + 2 || frame.neckTip >= 3
        }, "rising, no thin thread ever stretches from the island to a drop still far off")
    }

    private static func elements(_ path: CGPath) -> [Int32] {
        var kinds: [Int32] = []
        path.applyWithBlock { kinds.append($0.pointee.type.rawValue) }
        return kinds
    }
}
