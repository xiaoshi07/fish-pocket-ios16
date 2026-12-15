import Foundation

// A route card's ends named after points earlier cards showed (`app/DshIOS/Models/DeviceOutcome.swift`).
// Run with `scripts/test-swift-units.sh`.

@main
enum DeviceOutcomeTests {
    static func main() {
        var failures = 0
        func expect(_ ok: Bool, _ what: String) {
            if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what)") }
        }

        func point(_ latitude: Double, _ longitude: Double) -> JSON {
            .object(["latitude": .number(latitude), "longitude": .number(longitude)])
        }
        func outcome(_ card: JSON) -> DeviceOutcome {
            DeviceOutcome(.object(["callId": .string("c"), "capability": .string("maps"), "card": card]))!
        }
        let here = JSON.object(["kind": .string("here"), "latitude": .number(31.223505), "longitude": .number(121.44532)])
        let places = JSON.object([
            "kind": .string("places"),
            "places": .array([.object(["name": .string("星巴克"), "latitude": .number(31.2245), "longitude": .number(121.4421)])]),
            "others": .array([.object(["name": .string("Blue Bottle"), "latitude": .number(31.22268), "longitude": .number(121.45236)])]),
        ])
        let known = NamedPoint.points(in: here) + NamedPoint.points(in: places)
        expect(known.count == 3, "a places card gives what it draws and what it only keeps")

        // The model passes back what it read, rounded to five places.
        let route = outcome(.object(["kind": .string("route"), "from": point(31.22350, 121.44532), "to": point(31.22268, 121.45236)]))
            .namingRouteEnds(after: known)
        expect(route.card["from"]["here"].bool == true, "a start where the phone was")
        expect(route.card["from"]["name"].isNull, "where the phone was has no name of its own")
        expect(route.card["to"]["name"].string == "Blue Bottle", "an end found past the drawn three")

        let far = outcome(.object(["kind": .string("route"), "from": point(31.2300, 121.4400), "to": point(31.2245, 121.4421)]))
            .namingRouteEnds(after: known)
        expect(far.card["from"]["name"].isNull && far.card["from"]["here"].isNull, "an end some hundreds of metres from anything stays unnamed")
        expect(far.card["to"]["name"].string == "星巴克", "the other end is still named")

        // Two points at the same spot: the later card wins.
        let again = NamedPoint.points(in: .object(["kind": .string("places"), "places": .array([
            .object(["name": .string("星巴克（1788 广场店）"), "latitude": .number(31.2245), "longitude": .number(121.4421)]),
        ])]))
        let latest = outcome(.object(["kind": .string("route"), "from": point(31.2235, 121.4453), "to": point(31.2245, 121.4421)]))
            .namingRouteEnds(after: known + again)
        expect(latest.card["to"]["name"].string == "星巴克（1788 广场店）", "on a tie the later point names the end")

        let event = outcome(.object(["kind": .string("event"), "event": .object(["title": .string("x")])]))
        expect(event.namingRouteEnds(after: known) == event, "a card that is not a route is left as it was")

        // Which of a turn's cards to leave out.
        func record(_ capability: String, card: JSON? = nil, refused: String? = nil) -> DeviceOutcome {
            var fields: [String: JSON] = ["callId": .string("c"), "capability": .string(capability)]
            if let card { fields["card"] = card }
            if let refused { fields["refused"] = .string(refused) }
            return DeviceOutcome(.object(fields))!
        }
        let alarms = JSON.object(["kind": .string("alarms"), "alarms": .array([.object(["hour": .number(7), "minute": .number(30)])])])
        let alarmSet = JSON.object(["kind": .string("alarm"), "action": .string("created"), "alarm": .object(["hour": .number(7)])])
        expect(record("alarm", card: alarms).isList && !record("alarm", card: alarms).isWrite, "a list is a list")
        expect(record("alarm", card: alarmSet).isWrite && !record("alarm", card: alarmSet).isList, "a change is a change")

        // Looked, set one, looked again: only the alarm that was set.
        let looked = DeviceOutcome.hidden(in: [
            ("a", [record("alarm", card: alarms)]),
            ("b", [record("reminders", refused: "off")]),
            ("c", [record("alarm", card: alarmSet)]),
            ("d", [record("alarm", card: alarms)]),
        ])
        expect(looked == ["a#0", "d#0"], "the lists around a change are left out, the refusal of another capability stays")

        // Only lists: they all stay, and so do a search's places beside a change of another capability.
        let browsing = DeviceOutcome.hidden(in: [
            ("a", [record("alarm", card: alarms)]),
            ("b", [record("maps", card: places)]),
            ("c", [record("calendar", card: .object(["kind": .string("event"), "action": .string("created")]))]),
        ])
        expect(browsing.isEmpty, "a list with no change of its own capability stays")

        // Off, then on and run again: the first refusal goes.
        let retried = DeviceOutcome.hidden(in: [
            ("a", [record("alarm", refused: "off")]),
            ("b", [record("alarm", card: alarmSet)]),
        ])
        expect(retried == ["a#0"], "a refusal the agent got past is left out")

        // A service asked for twice in a turn: one card, the later. Another service, a refusal and a
        // change beside them are their own.
        func offer(_ id: String) -> DeviceOutcome {
            record("connectors", card: .object(["kind": .string("connector"), "id": .string(id), "name": .string(id)]))
        }
        expect(offer("github").isConnectorOffer && !offer("github").isList && !offer("github").isWrite, "an offer is neither a list nor a change")
        expect(!record("alarm", card: alarmSet).isConnectorOffer, "a capability's card is no offer")
        let offered = DeviceOutcome.hidden(in: [
            ("a", [offer("github")]),
            ("b", [offer("notion"), record("alarm", refused: "off")]),
            ("c", [offer("github"), record("alarm", card: alarmSet)]),
        ])
        expect(offered == ["a#0", "b#1"], "the earlier card for the same service goes; the other service stays")

        // The refusals the agent waits on: in order, without the one it got past.
        let name = { (id: String) -> String in ["calendar": "日历", "reminders": "提醒事项", "alarm": "闹钟", "photos": "照片"][id] ?? id }
        // As the app lists names, in the Mac's own way.
        let calendarAndRemindersNamed = ["日历", "提醒事项"].formatted(.list(type: .and))
        let refused: [(callId: String, outcomes: [DeviceOutcome])] = [
            ("a", [record("calendar", refused: "off")]),
            ("b", [record("reminders", refused: "off"), record("alarm", refused: "off")]),
            ("c", [record("alarm", card: alarmSet), record("photos", refused: "read-only")]),
        ]
        let drawn = DeviceOutcome.waiting(in: [.said("看看"), .work(refused)], naming: name)
        expect(drawn.map(\.key) == ["a#0", "b#0", "c#1"], "a turn's refusals, in order, without the one the agent got past")
        expect(drawn.map(\.writable) == [false, false, true], "a read-only refusal is fixed by its write setting")

        // Calendar and reminders both off, both switched on: one 「继续」 for both, on the last card.
        let both = Array(drawn.prefix(2))
        let all = DeviceContinue(both) { _ in true }
        expect(all?.host == "b#0", "the last fixed card offers 「继续」")
        expect(all?.switchedOn == ["calendar", "reminders"] && all?.writable == [], "it speaks for every capability switched on, in order")
        expect(all?.message(naming: name) == "\(calendarAndRemindersNamed)都已开启，继续。", "and names each")

        // Only the first switched on: it offers 「继续」 for itself alone.
        let first = DeviceContinue(both) { $0.capability == "calendar" }
        expect(first?.host == "a#0" && first?.switchedOn == ["calendar"], "with one fixed, that one offers it for itself")
        expect(first?.message(naming: name) == "日历已开启，继续。", "and names it alone")
        let second = DeviceContinue(both) { $0.capability == "reminders" }
        expect(second?.host == "b#0" && second?.switchedOn == ["reminders"], "the other way round, likewise")
        expect(DeviceContinue(both) { _ in false } == nil, "nothing fixed, no 「继续」")

        // One switched on and one allowed to change things: both said, each as what was fixed.
        let mixed = DeviceContinue(drawn) { _ in true }
        expect(mixed?.host == "c#1", "a write setting fixed last offers it")
        expect(mixed?.switchedOn == ["calendar", "reminders"] && mixed?.writable == ["photos"], "switched on and writable kept apart")
        expect(mixed?.message(naming: name) == "\(calendarAndRemindersNamed)都已开启，照片可以修改了，继续。", "and said apart")

        // Refused both, went on with the calendar alone: the reminders wait past that turn, and its
        // card offers 「继续」 for them once they are on.
        let calendarAndReminders: DeviceStep = .work([("a", [record("calendar", refused: "off"), record("reminders", refused: "off")])])
        let calendarRead: DeviceStep = .work([("b", [record("calendar", card: .object(["kind": .string("events"), "events": .array([.object(["title": .string("大雪")])])]))])])
        let partly = DeviceOutcome.waiting(in: [.said("查日历和提醒"), calendarAndReminders, .said("日历已开启，继续。"), calendarRead], naming: name)
        expect(partly.map(\.key) == ["a#1"], "a refusal 「继续」 left out still waits")
        expect(DeviceContinue(partly) { _ in true }?.message(naming: name) == "提醒事项已开启，继续。", "its 「继续」 names it alone")

        // The calendar read again came out empty: no card, but 「继续」 spoke for it, so it waits no more.
        let emptyRead = DeviceOutcome.waiting(in: [calendarAndReminders, .said("日历已开启，继续。")], naming: name)
        expect(emptyRead.map(\.key) == ["a#1"], "what 「继续」 spoke for waits no more, card or not")
        let bothSaid = DeviceOutcome.waiting(in: [calendarAndReminders, .said("\(calendarAndRemindersNamed)都已开启，继续。")], naming: name)
        expect(bothSaid.isEmpty, "a 「继续」 for both leaves nothing waiting")

        // Anything else the user sends ends the wait: an old refusal does not ride along later.
        let movedOn = DeviceOutcome.waiting(in: [calendarAndReminders, .said("算了，帮我写首诗")], naming: name)
        expect(movedOn.isEmpty, "a message of the user's own ends the wait")
        let later = DeviceOutcome.waiting(in: [
            .work([("a", [record("calendar", refused: "off")])]), .said("看看提醒事项"),
            .work([("b", [record("reminders", refused: "off")])]),
        ], naming: name)
        expect(later.map(\.key) == ["b#0"], "only the refusals since the user last wrote")
        expect(DeviceOutcome.waiting(in: [calendarAndReminders, .said(nil)], naming: name).isEmpty, "so does an automation, or a photo")
        let unlike = DeviceOutcome.waiting(in: [calendarAndReminders, .said("日历已开启，继续吧")], naming: name)
        expect(unlike.isEmpty, "words that only look like 「继续」 are the user's own")

        // Refused again in a later turn: the earlier card has had its say.
        let refusedAgain = DeviceOutcome.waiting(in: [
            calendarAndReminders, .said("日历已开启，继续。"),
            .work([("b", [record("reminders", refused: "denied")])]),
        ], naming: name)
        expect(refusedAgain.map(\.key) == ["b#0"] && refusedAgain.first?.kind == "denied", "a later refusal of the same capability takes over")

        print(failures == 0 ? "all passed" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
