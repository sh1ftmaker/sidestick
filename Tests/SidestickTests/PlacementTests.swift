import CoreGraphics
import Testing
@testable import Sidestick

@Suite struct PlacementTests {
    let area = CGRect(x: 0, y: 70, width: 1470, height: 850), size = KeyboardView.size
    func place(_ avoid: [CGRect], window: CGRect? = nil, current: CGRect? = nil) -> CGRect {
        Placement.frame(size: size, in: area, avoid: avoid, window: window, current: current)
    }
    @Test func staysAtTheBottomWhenTheBoxIsAbove() {
        let r = place([CGRect(x: 400, y: 700, width: 500, height: 40)])
        #expect(r.minY == 94 && abs(r.midX - 735) < 1 && r.size == size)
    }
    @Test func movesUpForAChatBoxAtTheBottom() {
        let box = CGRect(x: 300, y: 90, width: 800, height: 120)
        #expect(!place([box]).intersects(box) && place([box]).minY > 400)
    }
    @Test func neverCoversAnyBoxThatLeavesRoom() {
        for x in stride(from: 0.0, to: 1200, by: 50) { for y in stride(from: 70.0, to: 860, by: 30) { for h in [24.0, 60, 100] {
            let box = CGRect(x: x, y: y, width: 260, height: h)
            #expect(!place([box]).intersects(box), "\(box)")
            #expect(area.contains(place([box])))
        } } }
    }
    @Test func shrinksForABoxInTheMiddle() {
        let box = CGRect(x: 335, y: 420, width: 800, height: 150), r = place([box])
        #expect(!r.intersects(box) && r.width < size.width && r.width >= size.width * 0.68)
        #expect(place([CGRect(x: 335, y: 700, width: 800, height: 60)]).size == size)
    }
    @Test func aBigEditorKeepsOnlyTheCursorLineClear() {
        let editor = CGRect(x: 0, y: 70, width: 1470, height: 420), line = CGRect(x: 200, y: 100, width: 480, height: 80)
        let r = place([CGRect(x: 0, y: 70, width: 1470, height: 850), line])
        #expect(!r.intersects(line) && r.minY > 180)
        #expect(!place([editor, line]).intersects(line))
    }
    @Test func staysPutUntilItIsInTheWay() {
        let now = CGRect(origin: CGPoint(x: 345, y: 534), size: size)
        #expect(place([CGRect(x: 400, y: 200, width: 300, height: 40)], current: now) == now)
        #expect(place([CGRect(x: 400, y: 600, width: 300, height: 40)], current: now) != now)
    }
    @Test func leavesSmallWindowsInView() {
        // Spotlight: the field is at the top of a window whose results reach down.
        let window = CGRect(x: 435, y: 300, width: 600, height: 420), field = CGRect(x: 450, y: 670, width: 570, height: 40)
        let r = place([field], window: window), i = r.intersection(window)
        #expect((i.isNull ? 0 : i.width * i.height) < size.width * size.height * 0.5)
    }
}
