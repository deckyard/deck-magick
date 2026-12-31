# SPDX-License-Identifier: LGPL-3.0-only
# SPDX-FileCopyrightText: Copyright (C) 2026 mplx <mplx@jennifer-lang.dev>
# pragma-jennifer-version: >=0.31.0

# magick - white-box tests for the core topic, and the helpers the live
# tests share. Spliced into magick_test.j via include.

# Whether ImageMagick 7 runs here; the live tests return early without it.
def hasMagick as bool init available(config());

/**
 * Mark a call that should have thrown. The error reaches the test's own
 * `catch`, whose assertions on kind and message then fail.
 *
 * @param what {string} what got through
 * @throws {Error} always, with `kind` `"missed"`
 */
func missed(what as string) {
    throw Error{kind: "missed", message: $what};
}

/**
 * The message a pinned file name fails with.
 *
 * @param path {string} the file name
 * @return {string} the message; "" when it passes
 */
func refusal(path as string) {
    try {
        pinned(config(), $path, "");
    } catch (e) {
        testing.assertEqual($e.kind, ERROR_KIND);
        return $e.message;
    }
    return "";
}

/**
 * A fresh directory for a live test, and an image in it made by ImageMagick
 * directly: `w`x`h` of one colour.
 *
 * @param name {string} the image's file name
 * @param size {string} e.g. `64x48`
 * @param fill {string} the colour
 * @return {string} the directory
 */
func scratch(name as string, size as string, fill as string) {
    def dir as string init fs.makeTempDir(os.tempDir(), "magick-test-");
    paint($dir, $name, $size, $fill);
    return $dir;
}

/**
 * Make an image of one colour with ImageMagick directly.
 *
 * @param dir {string} the directory
 * @param name {string} the file name
 * @param size {string} e.g. `64x48`
 * @param fill {string} the colour
 */
func paint(dir as string, name as string, size as string, fill as string) {
    def r as os.Result init os.run(["magick", "-size", $size, "xc:" + $fill, $dir + "/" + $name]);
    testing.assertEqual($r.exitCode, 0);
}

# A command past its timeout is killed and raises kind "timeout". `sleep`
# stands in for a hanging magick, so this runs without ImageMagick too.
func testACommandPastItsTimeoutIsKindTimeout() {
    def c as Config init withTimeout(config(), 1000);
    try {
        execute($c, ["sleep", "5"], "sleep");
        missed("a hanging command");
    } catch (e) {
        testing.assertEqual($e.kind, "timeout");
        testing.assertEqual($e.message, "magick: sleep: killed after 1000 ms");
    }
}

func testFileNamesAreChecked() {
    testing.assertEqual(refusal("photo.png"), "");
    testing.assertEqual(refusal("/srv/up/IMG_0001.JPG"), "");
    testing.assertEqual(refusal("C:/a.png"), "");
    for (def bad in [
        "",
        "-write.png",
        "@list.png",
        "|cat x.png",
        "msl:x.png",
        "https://evil/x.png",
        "x.png[0]",
        "frame%d.png",
        "a\nb.png",
        "ephemeral:x.png",
        "text:x.png",
        "*.png",
        "?.png",
        "x[ab].png",
        convert.fromCodepoint(123) + "a,b" + convert.fromCodepoint(125) + ".png",
        "~/x.png"
    ]) {
        testing.assertTrue(refusal($bad) != "");
    }
    testing.assertTrue(strings.contains(refusal("notes.txt"), "cannot tell the format"));
    testing.assertTrue(strings.contains(refusal("logo.svg"), "SVG is not allowed"));
    testing.assertTrue(strings.contains(refusal("doc.pdf"), "PDF is not allowed"));
}

func testFormatsArePinned() {
    def c as Config init config();
    testing.assertEqual(pinned($c, "a.jpg", ""), "JPEG:a.jpg");
    testing.assertEqual(pinned($c, "dir.v2/a.TIFF", ""), "TIFF:dir.v2/a.TIFF");
    testing.assertEqual(pinned($c, "blob", "png"), "PNG:blob");
    testing.assertEqual(pinned(allowFormat($c, "svg"), "logo.svg", ""), "SVG:logo.svg");
    testing.assertEqual(coderFor("noext"), "");
    testing.assertEqual(coderFor("a.b/noext"), "");
    def only as Config init withFormats($c, ["png", "webp"]);
    testing.assertEqual($only.formats, ["PNG", "WEBP"]);
    testing.assertEqual(lists.contains(defaultFormats(), "SVG"), false);
}

func badFormatName() {
    withFormats(config(), ["PNG:"]);
}

func badLimit() {
    withLimits(config(), "lots", "1GiB", "64MP", "8KP");
}

func shortTimeout() {
    withTimeout(config(), 10);
}

func optionAsBinary() {
    withBinary(config(), "-version");
}

func testConfiguration() {
    def c as Config init config();
    testing.assertEqual($c.binary, "magick");
    testing.assertEqual(withBinary($c, "/opt/im7/bin/magick").binary, "/opt/im7/bin/magick");
    def l as Config init withLimits($c, "512MiB", "2GiB", "64MP", "8KP");
    testing.assertEqual([$l.memory, $l.disk, $l.area, $l.side], ["512MiB", "2GiB", "64MP", "8KP"]);
    testing.assertEqual(withTimeout($c, 5000).timeoutMs, 5000);
    testing.assertThrows("badFormatName", ERROR_KIND);
    testing.assertThrows("badLimit", ERROR_KIND);
    testing.assertThrows("shortTimeout", ERROR_KIND);
    testing.assertThrows("optionAsBinary", ERROR_KIND);
}

func testEveryCommandCarriesTheLimits() {
    def c as Config init withTimeout(config(), 2500);
    def argv as list of string init commandLine($c, "identify", ["PNG:a.png"]);
    testing.assertEqual($argv[0], "magick");
    testing.assertEqual($argv[1], "identify");
    testing.assertEqual($argv[2..5], ["-limit", "memory", "256MiB"]);
    testing.assertTrue(lists.contains($argv, "area"));
    testing.assertEqual($argv[len($argv) - 4..], ["-limit", "time", "3", "PNG:a.png"]);
}

func testErrorLines() {
    def err as string init "magick: unknown property @ warning/property.c/x\n" +
        "magick: improper image header `a.png' @ error/png.c/ReadPNGImage/3956.\n";
    testing.assertTrue(strings.contains(firstError($err), "improper image header"));
    testing.assertTrue(
        strings.contains(firstError("magick: only a warning/x\n"), "only a warning"));
    testing.assertEqual(firstError(""), "failed without a message");
    try {
        checked(os.Result{exitCode: 1, stdout: "", stderr: "magick: boom\n"}, "write x.png");
        missed("a failed command passed");
    } catch (e) {
        testing.assertEqual($e.message, "magick: write x.png: magick: boom");
    }
}

func testAMissingBinaryIsADeckError() {
    def c as Config init withBinary(config(), "/nonexistent/magick");
    testing.assertEqual(available($c), false);
    try {
        version($c);
        missed("a missing binary ran");
    } catch (e) {
        testing.assertEqual($e.kind, ERROR_KIND);
        testing.assertTrue(strings.contains($e.message, "is ImageMagick 7 installed"));
    }
}

/**
 * A script that stands in for `magick` and writes its process id to `pid`.
 *
 * @param dir {string} the directory to write it to
 * @param body {string} the shell commands
 * @return {string} the program
 */
func fake(dir as string, body as string) {
    def path as string init $dir + "/magick";
    fs.writeString($path, "#!/bin/sh\necho $$ > '" + $dir + "/pid'\n" + $body + "\n");
    fs.chmod($path, 0o700);
    return $path;
}

/**
 * Whether a program of `fake` still runs a second later: a killed process
 * takes a moment to go.
 *
 * @param file {string} the file that holds its id
 * @return {bool} whether it does
 */
func stillRuns(file as string) {
    for (def i in 0..100) {
        if (not alive($file)) {
            return false;
        }
        time.sleep(time.fromMilliseconds(10));
    }
    return true;
}

/**
 * Whether a process runs; one that has ended but is not reaped yet does not.
 *
 * @param file {string} the file that holds its id
 * @return {bool} whether it does
 */
func alive(file as string) {
    def pid as string init strings.trim(fs.readString($file));
    if (fs.isDir("/proc/self")) {
        # Linux; the CI image has no `ps`
        try {
            return not strings.contains(fs.readString("/proc/" + $pid + "/status"), "State:\tZ");
        } catch (e) {
            return false;
        }
    }
    def r as os.Result init os.run(["ps", "-o", "stat=", "-p", $pid]);
    return $r.exitCode == 0 and not strings.startsWith(strings.trim($r.stdout), "Z");
}

# A program that ignores SIGTERM: a loop, so that no `sleep` outlives it long.
def const STUBBORN as string init "trap '' TERM\ni=0\n" +
    "while [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done";

func testATimeoutStopsAProgramThatIgnoresSigterm() {
    def dir as string init fs.makeTempDir();
    defer fs.removeAll($dir);
    def c as Config init withTimeout(withBinary(config(), fake($dir, STUBBORN)), 1000);
    def started as time.Time init time.now();
    testing.assertThrowsArgs("identify", [$c, "a.png"], "timeout");
    testing.assertTrue(time.milliseconds(time.sub(time.now(), $started)) < 6000);
    testing.assertFalse(stillRuns($dir + "/pid"));
}

func testCancellingATaskStopsItsProgram() {
    for (def body in ["exec sleep 10", STUBBORN]) {
        def dir as string init fs.makeTempDir();
        defer fs.removeAll($dir);
        def c as Config init withBinary(config(), fake($dir, $body));
        def running as task of Info init spawn {
            return identify($c, "a.png");
        };
        while (not fs.exists($dir + "/pid")) {
            time.sleep(time.fromMilliseconds(10));
        }
        time.sleep(time.fromMilliseconds(100));
        task.cancel($running);
        def kind as string init "";
        try {
            task.wait($running);
        } catch (e) {
            $kind = $e.kind;
        }
        testing.assertEqual($kind, "cancelled");
        testing.assertFalse(stillRuns($dir + "/pid"));
    }
}

func testStoppingReachesTheProgramsItStarted() {
    # a delegate in the background that ignores SIGTERM, below a magick that
    # hangs and one that ends when asked to
    def delegate as string init "(trap '' TERM; exec sleep 20) &\necho $! > ";
    for (def body in [STUBBORN, "exec sleep 20"]) {
        def dir as string init fs.makeTempDir();
        defer fs.removeAll($dir);
        def c as Config init withTimeout(
            withBinary(config(), fake($dir, $delegate + "'" + $dir + "/child'\n" + $body)),
            1000);
        testing.assertThrowsArgs("identify", [$c, "a.png"], "timeout");
        testing.assertFalse(stillRuns($dir + "/pid"));
        testing.assertFalse(stillRuns($dir + "/child"));
    }
}

func testOutputThatIsNotUtf8() {
    def dir as string init fs.makeTempDir();
    defer fs.removeAll($dir);
    def c as Config init withBinary(
        config(),
        fake($dir, "printf 'magick: caf\\351 @ error/x\\n' >&2; exit 1"));
    try {
        identify($c, "a.png");
        missed("a failed command");
    } catch (e) {
        testing.assertEqual($e.kind, ERROR_KIND);
        testing.assertTrue(strings.endsWith($e.message, "magick: café @ error/x"));
    }
    $c = withBinary(config(), fake($dir, "printf 'caf\\351'"));
    testing.assertThrowsArgs("identify", [$c, "a.png"], ERROR_KIND);
}

func testIdentifyFieldsMustBeIntegers() {
    testing.assertEqual(toInt("width", " 12 "), 12);
    testing.assertThrowsArgs("toInt", ["width", "12.5"], ERROR_KIND);
    testing.assertThrowsArgs("toInt", ["width", ""], ERROR_KIND);
}
