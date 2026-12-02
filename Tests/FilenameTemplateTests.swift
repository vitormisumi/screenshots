import AppKit
import CoreGraphics
import ImageIO
import XCTest

@testable import Screenshots

final class FilenameTemplateTests: XCTestCase {
    // MARK: - Render

    func testRenderSubstitutesEveryTokenInFixedTimeZone() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let date = try utcDate(year: 2026, month: 3, day: 8, hour: 6, minute: 30)

        let rendered = FilenameTemplate.render(
            template: "{yyyy}-{MM}-{dd} {HH}.{mm}.{ss}",
            kind: .screen,
            date: date,
            timeZone: timeZone
        )

        XCTAssertEqual(rendered, "2026-03-08 01.30.00")
    }

    func testRenderFollowsDaylightSavingTransition() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let before = try utcDate(year: 2026, month: 3, day: 8, hour: 6, minute: 30)
        let after = try utcDate(year: 2026, month: 3, day: 8, hour: 7, minute: 30)
        let template = "{HH}:{mm}"

        XCTAssertEqual(
            FilenameTemplate.render(template: template, kind: .area, date: before, timeZone: timeZone),
            "01:30"
        )
        XCTAssertEqual(
            FilenameTemplate.render(template: template, kind: .area, date: after, timeZone: timeZone),
            "03:30"
        )
    }

    func testKindTokenUsesCapitalisedName() {
        XCTAssertEqual(FilenameTemplate.render(template: "{kind}", kind: .screen), "Screen")
        XCTAssertEqual(FilenameTemplate.render(template: "{kind}", kind: .area), "Area")
        XCTAssertEqual(FilenameTemplate.render(template: "{kind}", kind: .window), "Window")
    }

    func testUnknownTokenStaysLiteral() throws {
        let date = try utcDate(year: 2026, month: 12, day: 2, hour: 9, minute: 5)

        let rendered = FilenameTemplate.render(
            template: "{foo}-{yyyy}",
            kind: .window,
            date: date,
            timeZone: TimeZone(secondsFromGMT: 0)!
        )

        XCTAssertEqual(rendered, "{foo}-2026")
    }

    func testRenderReturnsBaseNameWithoutExtension() {
        let rendered = FilenameTemplate.render(template: "Shot {kind}", kind: .screen)

        XCTAssertEqual(rendered, "Shot Screen")
        XCTAssertFalse(rendered.hasSuffix(".png"))
    }

    // MARK: - Sanitize

    func testSanitizeReplacesSlashesAndColons() {
        XCTAssertEqual(FilenameTemplate.sanitize("a/b:c"), "a-b-c")
        XCTAssertEqual(FilenameTemplate.sanitize("2026/03/08 10:30"), "2026-03-08 10-30")
    }

    func testSanitizeTrimsSurroundingWhitespace() {
        XCTAssertEqual(FilenameTemplate.sanitize("  Shot \n"), "Shot")
    }

    func testSanitizeFallsBackWhenEmpty() {
        XCTAssertEqual(FilenameTemplate.sanitize(""), "Screenshot")
        XCTAssertEqual(FilenameTemplate.sanitize("  \n\t"), "Screenshot")
    }

    // MARK: - Preview

    func testPreviewMatchesSanitizedRenderWithPNG() throws {
        let date = try utcDate(year: 2026, month: 3, day: 8, hour: 6, minute: 30)
        let template = "Shot {yyyy}/{MM}:{dd} {kind}"

        let expected = FilenameTemplate.sanitize(
            FilenameTemplate.render(template: template, kind: .area, date: date)
        ) + ".png"

        XCTAssertEqual(FilenameTemplate.preview(template: template, kind: .area, date: date), expected)
        XCTAssertTrue(expected.hasSuffix(".png"))
    }

    // MARK: - Unique URL

    func testUniqueURLUsesPreferredNameWhenFree() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = FilenameTemplate.uniqueURL(in: directory, preferredName: "Shot")

        XCTAssertEqual(url.lastPathComponent, "Shot.png")
        XCTAssertEqual(url.deletingLastPathComponent().path, directory.path)
    }

    func testUniqueURLAddsSuffixForEachCollision() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        try createFile(named: "Shot.png", in: directory)
        XCTAssertEqual(
            FilenameTemplate.uniqueURL(in: directory, preferredName: "Shot").lastPathComponent,
            "Shot 2.png"
        )

        try createFile(named: "Shot 2.png", in: directory)
        XCTAssertEqual(
            FilenameTemplate.uniqueURL(in: directory, preferredName: "Shot").lastPathComponent,
            "Shot 3.png"
        )

        try createFile(named: "Shot 3.png", in: directory)
        XCTAssertEqual(
            FilenameTemplate.uniqueURL(in: directory, preferredName: "Shot").lastPathComponent,
            "Shot 4.png"
        )
    }

    func testUniqueURLUsesInjectedExistenceCheck() {
        let directory = URL(fileURLWithPath: "/tmp/filename-template-tests", isDirectory: true)
        let taken: Set<String> = ["Shot.png", "Shot 2.png"]

        let url = FilenameTemplate.uniqueURL(in: directory, preferredName: "Shot") { candidate in
            taken.contains(candidate.lastPathComponent)
        }

        XCTAssertEqual(url.lastPathComponent, "Shot 3.png")
        XCTAssertEqual(url.deletingLastPathComponent().path, directory.path)
    }

    // MARK: - File writer

    func testWriterSavesReadablePNGAndCreatesMissingDirectory() throws {
        let base = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let directory = base.appendingPathComponent("nested/output", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))

        let image = try makeImage(width: 4, height: 3)
        let url = try ScreenshotFileWriter.save(
            image,
            in: directory,
            template: "Writer {kind}",
            kind: .screen,
            date: try utcDate(year: 2026, month: 3, day: 8, hour: 6, minute: 30)
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertEqual(url.lastPathComponent, "Writer Screen.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let decoded = try decode(url)
        XCTAssertEqual(decoded.width, 4)
        XCTAssertEqual(decoded.height, 3)
    }

    func testWriterUsesCollisionSuffixOnSecondSave() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try makeImage(width: 4, height: 3)

        let first = try ScreenshotFileWriter.save(
            image,
            in: directory,
            template: "Writer {kind}",
            kind: .screen
        )
        let second = try ScreenshotFileWriter.save(
            image,
            in: directory,
            template: "Writer {kind}",
            kind: .screen
        )

        XCTAssertEqual(first.lastPathComponent, "Writer Screen.png")
        XCTAssertEqual(second.lastPathComponent, "Writer Screen 2.png")
        XCTAssertNotEqual(first, second)
    }

    // MARK: - Pasteboard

    func testPasteboardWriterCopiesPNGAndTIFFData() throws {
        let pasteboard = NSPasteboard(
            name: NSPasteboard.Name("dev.vitor.screenshots.tests.\(UUID().uuidString)")
        )
        defer { pasteboard.releaseGlobally() }
        let image = try makeImage(width: 2, height: 2)

        XCTAssertTrue(PasteboardWriter.copy(image, to: pasteboard))

        XCTAssertTrue(pasteboard.types?.contains(.png) ?? false)
        XCTAssertTrue(pasteboard.types?.contains(.tiff) ?? false)

        let png = try XCTUnwrap(pasteboard.data(forType: .png))
        let tiff = try XCTUnwrap(pasteboard.data(forType: .tiff))
        XCTAssertEqual(try decode(png).width, 2)
        XCTAssertEqual(try decode(png).height, 2)
        XCTAssertEqual(try decode(tiff).width, 2)
        XCTAssertEqual(try decode(tiff).height, 2)
    }

    // MARK: - Helpers

    private func utcDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int = 0) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let components = DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        return try XCTUnwrap(calendar.date(from: components))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("filename-template-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func createFile(named name: String, in directory: URL) throws {
        try Data().write(to: directory.appendingPathComponent(name))
    }

    private func makeImage(width: Int, height: Int) throws -> CGImage {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func decode(_ url: URL) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private func decode(_ data: Data) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }
}
