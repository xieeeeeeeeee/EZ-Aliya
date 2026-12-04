# Document exporter contract checks

Run `./tools/document-exporter-tests/run.ps1` from PowerShell on the development machine.
The script uses the cached Kotlin compiler and installed Android SDK, and downloads
the JVM `org.json` implementation to the temporary directory on its first run.
The JSON jar and test Context are never included in the Android application.

The harness compiles the real DocumentExporter against Android API 36, then runs
its Office generation and input validation on the JVM. It parses every XML part,
checks relationship targets, verifies Chinese and emoji text, checks continuation
slide widths and overflow content retention, and rejects unsupported formats,
malformed input, more than 40 sections, and more than 80,000 total characters.

Fixtures are written under `%TEMP%/qingliao-exporter-tests` for independent Office
reader validation. `fixture.docx`, `fixture.pptx` and `overflow.pptx` are reusable
examples. The overflow fixture includes 1,000 Chinese/English paragraphs and a
long section heading.

PDF rendering needs an Android runtime; the JVM harness only compiles that path.
Before release, generate all three formats on an Android phone, save them with
the system document picker, reopen the Office files in a supported viewer, and
inspect PDF Chinese glyphs and page boundaries. No Android device was connected
during implementation. The generated Office documents contain editable text;
this exporter does not create chart or table objects.
