$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$out = Join-Path $env:TEMP 'qingliao-exporter-tests'
New-Item -ItemType Directory -Force $out | Out-Null
$cache = Join-Path $env:USERPROFILE '.gradle/caches/modules-2/files-2.1'
function Find-Jar($group, $artifact, $version) {
    (Get-ChildItem (Join-Path $cache "$group/$artifact/$version") -Filter '*.jar' -Recurse | Select-Object -First 1).FullName
}
$stdlib = Find-Jar 'org.jetbrains.kotlin' 'kotlin-stdlib' '2.2.20'
$compiler = Find-Jar 'org.jetbrains.kotlin' 'kotlin-compiler-embeddable' '2.2.20'
$script = Find-Jar 'org.jetbrains.kotlin' 'kotlin-script-runtime' '2.2.20'
$reflect = Find-Jar 'org.jetbrains.kotlin' 'kotlin-reflect' '1.6.10'
$coroutines = Find-Jar 'org.jetbrains.kotlinx' 'kotlinx-coroutines-core-jvm' '1.8.0'
$annotations = Find-Jar 'org.jetbrains' 'annotations' '13.0'
$json = Join-Path $out 'json.jar'
if (!(Test-Path $json)) { Invoke-WebRequest 'https://repo.maven.apache.org/maven2/org/json/json/20240303/json-20240303.jar' -OutFile $json }
$sdk = 'E:/anzhuo_sdk/platforms/android-36/android.jar'
$classes = Join-Path $out 'classes'
New-Item -ItemType Directory -Force $classes | Out-Null
javac -d $classes (Join-Path $PSScriptRoot 'Context.java')
if ($LASTEXITCODE -ne 0) { throw 'Context fixture compilation failed' }
$source = Join-Path $repo 'android/app/src/main/kotlin/cn/qingliao/qingliao/DocumentExporter.kt'
# A missing exporter is a failing behavior contract during the first RED run.
if (!(Test-Path $source)) { throw 'FAIL: DocumentExporter is not implemented; cannot generate an Office document' }
java -cp "$compiler;$stdlib;$script;$reflect;$coroutines;$annotations" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect -jvm-target 17 -classpath "$classes;$stdlib;$json;$sdk" -d $classes $source (Join-Path $PSScriptRoot 'ExporterHarness.kt')
if ($LASTEXITCODE -ne 0) { throw 'Exporter compilation failed' }
java -cp "$classes;$stdlib;$json;$sdk" cn.qingliao.qingliao.ExporterHarnessKt $out
if ($LASTEXITCODE -ne 0) { throw 'Exporter contract tests failed' }
