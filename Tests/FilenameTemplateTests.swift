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

    func testRenderUsesLocalTimeByDefault() throws {
        var components = Calendar.current.dateComponents([.year, .month, .day, .hour], from: Date())
        components.minute = 30
        components.second = 0
        let date = try XCTUnwrap(Calendar.current.date(from: components))

        let rendered = FilenameTemplate.render(template: "{HH}", kind: .screen, date: date)

        XCTAssertEqual(
            rendered,
            String(format: "%02d", Calendar.current.component(.hour, from: date))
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

    func testSanitizeStripsTrailingPNGCaseInsensitively() {
        XCTAssertEqual(FilenameTemplate.sanitize("Shot.png"), "Shot")
        XCTAssertEqual(FilenameTemplate.sanitize("Shot.PNG"), "Shot")
        XCTAssertEqual(FilenameTemplate.sanitize(" Shot.png "), "Shot")
    }

    func testSanitizeFallsBackAfterStrippingExtension() {
        XCTAssertEqual(FilenameTemplate.sanitize(".png"), "Screenshot")
        XCTAssertEqual(FilenameTemplate.sanitize(" .PNG "), "Screenshot")
    }

    func testSanitizeRemovesTraversalSegments() {
        XCTAssertEqual(FilenameTemplate.sanitize("../../evil"), "..-..-evil")
        XCTAssertEqual(FilenameTemplate.sanitize("/etc/passwd"), "-etc-passwd")
    }

    func testSanitizeKeepsUnicode() {
        XCTAssertEqual(FilenameTemplate.sanitize("截圖 café 2026"), "截圖 café 2026")
    }

    // MARK: - Preview

    func testPreviewRendersLiteralName() {
        XCTAssertEqual(
            FilenameTemplate.preview(template: "Shot {kind}", kind: .screen),
            "Shot Screen.png"
        )
    }

    func testPreviewDoesNotDoubleTheExtension() {
        XCTAssertEqual(FilenameTemplate.preview(template: "Shot.png", kind: .screen), "Shot.png")
        XCTAssertEqual(FilenameTemplate.preview(template: "Shot.PNG", kind: .screen), "Shot.png")
    }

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

    func testUniqueURLFindsNameAfterOneHundredCollisions() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        for index in 1...100 {
            let name = index == 1 ? "Shot.png" : "Shot \(index).png"
            try createFile(named: name, in: directory)
        }

        XCTAssertEqual(
            FilenameTemplate.uniqueURL(in: directory, preferredName: "Shot").lastPathComponent,
            "Shot 101.png"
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
        let date = try utcDate(year: 2026, month: 3, day: 8, hour: 6, minute: 30)
        let url = try ScreenshotFileWriter.save(
            image,
            in: directory,
            template: "Writer {kind}",
            kind: .screen,
            date: date
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        XCTAssertEqual(url.lastPathComponent, "Writer Screen.png")
        XCTAssertEqual(
            url.lastPathComponent,
            FilenameTemplate.preview(template: "Writer {kind}", kind: .screen, date: date)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let decoded = try decode(url)
        XCTAssertEqual(decoded.width, 4)
        XCTAssertEqual(decoded.height, 3)
    }

    func testWriterCollisionDoesNotOverwriteFirstFile() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstImage = try makeImage(width: 4, height: 3, red: 0.9, green: 0.1, blue: 0.1)
        let secondImage = try makeImage(width: 4, height: 3, red: 0.1, green: 0.8, blue: 0.2)

        let first = try ScreenshotFileWriter.save(
            firstImage,
            in: directory,
            template: "Writer {kind}",
            kind: .screen
        )
        let second = try ScreenshotFileWriter.save(
            secondImage,
            in: directory,
            template: "Writer {kind}",
            kind: .screen
        )

        XCTAssertEqual(first.lastPathComponent, "Writer Screen.png")
        XCTAssertEqual(second.lastPathComponent, "Writer Screen 2.png")
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))

        let firstPixel = try pixel(of: decode(first))
        XCTAssertEqual(firstPixel.red, 0.9, accuracy: 0.05)
        XCTAssertEqual(firstPixel.green, 0.1, accuracy: 0.05)
        XCTAssertEqual(firstPixel.blue, 0.1, accuracy: 0.05)

        let secondPixel = try pixel(of: decode(second))
        XCTAssertEqual(secondPixel.red, 0.1, accuracy: 0.05)
        XCTAssertEqual(secondPixel.green, 0.8, accuracy: 0.05)
        XCTAssertEqual(secondPixel.blue, 0.2, accuracy: 0.05)
    }

    func testWriterNormalisesWideGamutImageToSRGB() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let displayP3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let image = try makeImage(width: 4, height: 3, colorSpace: displayP3)

        let url = try ScreenshotFileWriter.save(
            image,
            in: directory,
            template: "Writer {kind}",
            kind: .screen
        )

        let decoded = try decode(url)
        XCTAssertEqual(
            decoded.colorSpace?.name as String?,
            CGColorSpace.sRGB as String?
        )
    }

    func testWriterDoesNotOverwriteFileCreatedAfterTheExistenceCheck() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try makeImage(width: 2, height: 2)
        let racedContent = Data("created between check and write".utf8)
        var hasSimulatedRace = false

        let url = try ScreenshotFileWriter.save(
            image,
            in: directory,
            template: "Writer {kind}",
            kind: .screen,
            fileExists: { candidate in
                if !hasSimulatedRace, candidate.lastPathComponent == "Writer Screen.png" {
                    hasSimulatedRace = true
                    try? racedContent.write(to: candidate)
                    return false
                }
                return FileManager.default.fileExists(atPath: candidate.path)
            }
        )

        XCTAssertEqual(url.lastPathComponent, "Writer Screen 2.png")
        XCTAssertEqual(
            try Data(contentsOf: directory.appendingPathComponent("Writer Screen.png")),
            racedContent
        )
    }

    // MARK: - Pasteboard

    func testPasteboardWriterCopiesPNGAndTIFFData() throws {
        let pasteboard = NSPasteboard(
            name: NSPasteboard.Name("dev.vitor.screenshots.tests.\(UUID().uuidString)")
        )
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("stale", forType: .string))
        let image = try makeImage(width: 2, height: 2)

        XCTAssertTrue(PasteboardWriter.copy(image, to: pasteboard))

        let items = try XCTUnwrap(pasteboard.pasteboardItems)
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertTrue(item.types.contains(.png))
        XCTAssertTrue(item.types.contains(.tiff))
        XCTAssertFalse(item.types.contains(.string))
        XCTAssertNil(pasteboard.string(forType: .string))

        let png = try XCTUnwrap(pasteboard.data(forType: .png))
        let tiff = try XCTUnwrap(pasteboard.data(forType: .tiff))
        XCTAssertEqual(try decode(png).width, 2)
        XCTAssertEqual(try decode(png).height, 2)
        XCTAssertEqual(try decode(tiff).width, 2)
        XCTAssertEqual(try decode(tiff).height, 2)
    }

    func testPasteboardWriterNormalisesWideGamutImageToSRGB() throws {
        let pasteboard = NSPasteboard(
            name: NSPasteboard.Name("dev.vitor.screenshots.tests.\(UUID().uuidString)")
        )
        defer { pasteboard.releaseGlobally() }
        let displayP3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let image = try makeImage(width: 2, height: 2, colorSpace: displayP3)

        XCTAssertTrue(PasteboardWriter.copy(image, to: pasteboard))

        let png = try XCTUnwrap(pasteboard.data(forType: .png))
        XCTAssertEqual(
            try decode(png).colorSpace?.name as String?,
            CGColorSpace.sRGB as String?
        )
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

    private func makeImage(
        width: Int,
        height: Int,
        red: CGFloat = 0.2,
        green: CGFloat = 0.6,
        blue: CGFloat = 0.9,
        colorSpace: CGColorSpace? = nil
    ) throws -> CGImage {
        let space = try colorSpace ?? XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func pixel(of image: CGImage) throws -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(
            CGContext(
                data: &bytes,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (
            red: CGFloat(bytes[0]) / 255,
            green: CGFloat(bytes[1]) / 255,
            blue: CGFloat(bytes[2]) / 255
        )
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
