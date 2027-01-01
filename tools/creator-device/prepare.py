"""Generate an isolated XCTest host for synthetic Editor checks. No device or signing actions."""
from pathlib import Path
import json, plistlib, re, shutil, subprocess, sys

here = Path(__file__).resolve().parent
repo = here.parents[1]
with_hlg = sys.argv[2:] == ['--4k-hlg']
if len(sys.argv) != 2 and not with_hlg:
    raise SystemExit("Usage: prepare.py EMPTY_TEMP_DIRECTORY [--4k-hlg]")
work = Path(sys.argv[1]).resolve()
if work.exists() and any(work.iterdir()):
    raise SystemExit("Choose a new empty temporary directory for Editor Checks")
work.mkdir(exist_ok=True, parents=True)
tests = work / "Checks"
host = work / "Host"
tests.mkdir(exist_ok=True)
host.mkdir(exist_ok=True)
(host / 'Host.swift').write_text("""import SwiftUI
@main struct Host: App {
    var body: some Scene {
        WindowGroup { Text("Editor Checks") }
    }
}
""")
photos = repo / "App/Sources/Photos"
library = (photos / 'PhotoLibrary.swift').read_text()
library = library[library.index('@MainActor @Observable\nfinal class PhotoLibrary'):library.index('    /// The size the video is shown at')] + '}\n'
inbox = (photos / 'CreatorInbox.swift').read_text().split('\nextension PhotoLibrary {')[0]
inbox = inbox.replace('import Photos\n', '').replace('private static func resolve(', 'static func resolve(')
mock = (repo / 'tools/check-creator-scope.swift').read_text()
mock = mock.replace('@main struct ScopeCheck', 'struct ScopeCheck').replace('CreatorLookup.resolve', 'CreatorInbox.resolve')
(tests / 'Queries.swift').write_text(inbox + '\n' + library + '\n' + mock)
shutil.copy(photos/'ProjectStore.swift', tests)
shutil.copy(repo/'App/Sources/Screens/CreatorPanel.swift', tests)
shutil.copy(here/'CreatorDeviceTests.swift', tests)
for suite in ['CameraHandoffTests','CameraInteropTests','CreatorProjectTests']:
    s = (repo / 'Tests/BOKKICoreTests' / (suite + '.swift')).read_text()
    s = re.sub(r'URL\(fileURLWithPath: #filePath\)\.deletingLastPathComponent\(\)\s*\.deletingLastPathComponent\(\)\s*\.appendingPathComponent\("Fixtures/clips([^"]*)"\)', lambda m:'Bundle(for: '+suite+'.self).resourceURL!' + ('.appendingPathComponent("'+m[1][1:]+'")' if m[1] else ''),s)
    s = re.sub(r'LookLibrary.folder = root\.deletingLastPathComponent.*\n\s*\.appendingPathComponent\("App/Sources/Resources/Looks"\)', 'LookLibrary.folder = root', s)
    assert '#filePath' not in s
    (tests/(suite+'.swift')).write_text(s)
for file in (repo / 'Tests/Fixtures/clips').glob('camera-*.mov'):
    shutil.copy(file, tests)
shutil.copy(repo/'App/Sources/Resources/Looks/golden_years_film.cubebin', tests)
if with_hlg:
    # Tag a synthetic 10-bit pattern to exercise transport, not the camera response.
    raw = work / 'pattern.mov'
    subprocess.run(['ffmpeg', '-nostdin', '-loglevel', 'error', '-f', 'lavfi', '-i',
                    'testsrc2=size=3840x2160:rate=30000/1001,format=yuv420p10le',
                    '-frames:v', '90', '-c:v', 'libx265', '-preset', 'ultrafast', '-x265-params',
                    'pools=1:frame-threads=1:keyint=30:min-keyint=30:open-gop=0:bframes=2:scenecut=0:log-level=error',
                    '-tag:v', 'hvc1', '-video_track_timescale', '30000', raw], check=True)
    subprocess.run(['ffmpeg', '-nostdin', '-loglevel', 'error', '-i', raw, '-c:v', 'copy', '-bsf:v',
                    'hevc_metadata=colour_primaries=9:transfer_characteristics=18:matrix_coefficients=9',
                    '-tag:v', 'hvc1', '-movflags', '+write_colr', '-color_primaries', 'bt2020',
                    '-color_trc', 'arib-std-b67', '-colorspace', 'bt2020nc', tests/'camera-4k.mov'], check=True)
    shutil.copy(here/'HLGChecks.swift', tests)
for file in tests.glob('*.swift'):
    assert 'import Photos' not in file.read_text()
team = re.search(r'DEVELOPMENT_TEAM = (\w+);', (repo / 'App/BOKKI.xcodeproj/project.pbxproj').read_text())[1]
app_info = plistlib.loads((repo / 'App/Info-extra.plist').read_bytes())
# Declare the same type and CAM availability query without registering a document
# handler or the shipping app's URL scheme. Support all iPad orientations without changing the store app.
test_info = {
    'LSApplicationQueriesSchemes': ['bokkicam'],
    'UTImportedTypeDeclarations': app_info['UTImportedTypeDeclarations'],
    'UISupportedInterfaceOrientations': ['UIInterfaceOrientationPortrait'],
    'UISupportedInterfaceOrientations~ipad': [
        'UIInterfaceOrientationPortrait', 'UIInterfaceOrientationPortraitUpsideDown',
        'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight',
    ],
}
(work / 'CheckInfo.plist').write_bytes(plistlib.dumps(test_info))
spec = dict(name='EditorChecks',packages={'Engine': {'path': str(repo)}},
    settings={'base': {'DEVELOPMENT_TEAM':team, 'CODE_SIGN_STYLE':'Automatic','SWIFT_VERSION':'5.0','ENABLE_TESTABILITY':'YES','GENERATE_INFOPLIST_FILE':'YES','IPHONEOS_DEPLOYMENT_TARGET':'18.0','TARGETED_DEVICE_FAMILY':'1,2'}},
    targets={
        'EditorChecks': dict(type='application',platform='iOS',sources=['Host'],settings={'INFOPLIST_FILE':'CheckInfo.plist','PRODUCT_BUNDLE_IDENTIFIER':'com.bokki.editor.creatorchecks','INFOPLIST_KEY_UIApplicationSceneManifest_Generation':'YES','INFOPLIST_KEY_UILaunchScreen_Generation':'YES','INFOPLIST_KEY_CFBundleDisplayName':'Editor Checks'}),
        'Checks': dict(type='bundle.unit-test',platform='iOS',sources=['Checks'],settings={'PRODUCT_BUNDLE_IDENTIFIER':'com.bokki.editor.creatorchecks.tests'},dependencies=[{'target':'EditorChecks'},{'package':'Engine','product':'BOKKICore'}])},
    schemes={'EditorChecks':{'build':{'targets':{'EditorChecks':'all','Checks':['test']}},'test':{'targets':['Checks']}}})
(work/'project.json').write_text(json.dumps(spec))
subprocess.run(['xcodegen','generate','--spec','project.json'],cwd=work,check=True)
