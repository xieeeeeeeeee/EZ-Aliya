$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../../..'))
$classes = Join-Path ([IO.Path]::GetTempPath()) ('aliya-index-tests-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $classes | Out-Null
javac -encoding UTF-8 -d $classes (Join-Path $repo 'android/app/src/main/java/cn/qingliao/qingliao/LargeDocumentIndex.java') (Join-Path $repo 'android/app/src/main/java/cn/qingliao/qingliao/PptxSlideOrder.java') (Join-Path $PSScriptRoot 'LargeDocumentIndexHarness.java') (Join-Path $PSScriptRoot 'PptxSlideOrderHarness.java')
if ($LASTEXITCODE -ne 0) { throw 'Native reader harness compilation failed' }
java -Xmx64m -cp $classes cn.qingliao.qingliao.LargeDocumentIndexHarness
if ($LASTEXITCODE -ne 0) { throw 'Native index harness failed' }
java -Xmx64m -cp $classes cn.qingliao.qingliao.PptxSlideOrderHarness
if ($LASTEXITCODE -ne 0) { throw 'PPTX order harness failed' }
