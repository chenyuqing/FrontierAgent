#!/usr/bin/env python3
"""Build pinned, no-JIT ish libraries and bundle the actual Codex Linux CLI.

Host checks work with Command Line Tools. iOS slices require full Xcode.
Downloaded archives are hash checked. No installation into the system runtime.
"""
import argparse, hashlib, json, os, pathlib, plistlib, shutil, sqlite3, stat, struct, subprocess, sys, tarfile, urllib.request
ROOT = pathlib.Path(__file__).resolve().parents[1]
CACHE = ROOT / '.runtime-build'
VERSIONS = json.loads((ROOT / 'Runtime/versions.json').read_text())

def file_hash(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''): value.update(block)
    return value.hexdigest()

def build_inputs():
    return {name: file_hash(ROOT / name) for name in ['Runtime/Bridge/FAIsh.c', 'Runtime/Bridge/include/FAIsh.h', 'Runtime/versions.json', 'Scripts/prepare_codex.py']}

def run(args, **kw):
    print('+', ' '.join(map(str, args)), flush=True)
    subprocess.run(list(map(str, args)), check=True, **kw)

def download(name):
    spec = VERSIONS[name]; target = CACHE / (name + '.tar.gz')
    if target.exists() and hashlib.sha256(target.read_bytes()).hexdigest() == spec['sha256']: return target
    part = target.with_suffix('.partial')
    # curl resumes a large CLI archive across interrupted builds.
    run(['curl', '-fL', '--retry', '3', '--connect-timeout', '20', '--max-time', '1200', '-C', '-', spec['url'], '-o', part])
    if hashlib.sha256(part.read_bytes()).hexdigest() != spec['sha256']:
        raise RuntimeError(f'{name}: archive checksum mismatch; remove {part} and retry. Do not use this archive.')
    part.replace(target); return target

def source_tree(archive):
    dest = CACHE / 'ish-source'
    if dest.exists(): return dest
    dest.mkdir()
    with tarfile.open(archive) as tar:
        for m in tar.getmembers():
            parts = pathlib.PurePosixPath(m.name).parts[1:]
            if not parts: continue
            if '..' in parts or m.issym() or m.islnk():
                if m.issym() or m.islnk(): continue # build sources need no external symlinks
                raise RuntimeError('Unsafe archive member')
            out = dest.joinpath(*parts)
            if m.isdir(): out.mkdir(parents=True, exist_ok=True)
            elif m.isfile():
                out.parent.mkdir(parents=True, exist_ok=True)
                with tar.extractfile(m) as f, out.open('wb') as w: shutil.copyfileobj(f,w)
                out.chmod(m.mode & 0o777)
    return dest

def fake_root(alpine, codex):
    output = ROOT / 'Sources/FrontierCodex/Resources/Runtime'
    staging = CACHE / 'runtime-staging'
    if staging.exists(): shutil.rmtree(staging)
    data = staging / 'rootfs/data'; data.mkdir(parents=True)
    db = sqlite3.connect(staging / 'rootfs/meta.db')
    # iSH fakefs v3 schema; guest symlinks are plain host files with Linux metadata.
    db.executescript('CREATE TABLE meta(id INTEGER UNIQUE DEFAULT 0,db_inode INTEGER); INSERT INTO meta(db_inode) VALUES(0); CREATE TABLE stats(inode INTEGER PRIMARY KEY,stat BLOB); CREATE TABLE paths(path BLOB PRIMARY KEY,inode INTEGER REFERENCES stats(inode)); CREATE INDEX inode_to_path ON paths(inode,path); PRAGMA user_version=3;')
    def add(path, mode, content=b''):
        out = data / path.lstrip('/')
        if stat.S_ISDIR(mode): out.mkdir(parents=True, exist_ok=True)
        else: out.parent.mkdir(parents=True, exist_ok=True); out.write_bytes(content)
        cur = db.execute('INSERT INTO stats(stat) VALUES(?)', (struct.pack('<IIII',mode,0,0,0),))
        db.execute('INSERT INTO paths(path,inode) VALUES(?,?)', (path.encode(),cur.lastrowid))
    for p in ['', '/bin','/lib','/usr','/usr/bin','/usr/local','/usr/local/bin','/etc','/tmp','/root','/dev','/dev/pts','/proc','/fa']:
        add(p, stat.S_IFDIR | (0o1777 if p == '/tmp' else 0o755))
    with tarfile.open(alpine) as tar:
        for path in ['bin/busybox', 'lib/ld-musl-aarch64.so.1']:
            m = next(m for m in tar.getmembers() if m.name.lstrip('./') == path)
            add('/'+path, stat.S_IFREG | 0o755, tar.extractfile(m).read())
    for path in ['/bin/sh','/bin/uname','/usr/bin/env']:
        add(path, stat.S_IFLNK | 0o777, b'/bin/busybox')
    add('/etc/passwd',stat.S_IFREG | 0o644,b'root:x:0:0:root:/root:/bin/sh\n')
    add('/etc/hosts',stat.S_IFREG | 0o644,b'127.0.0.1 localhost\n')
    with tarfile.open(codex) as tar:
        members = [m for m in tar.getmembers() if m.isfile() and m.name == VERSIONS['codex']['member']]
        if len(members) != 1: raise RuntimeError('Unexpected Codex archive layout')
        binary=tar.extractfile(members[0]).read()
        if hashlib.sha256(binary).hexdigest() != VERSIONS['codex']['binary_sha256']: raise RuntimeError('Codex executable checksum mismatch')
        add('/usr/local/bin/codex',stat.S_IFREG | 0o755,binary)
    db.commit(); db.close()
    (staging / 'versions.json').write_text(json.dumps(VERSIONS,indent=2)+'\n')
    licenses = ROOT / 'Runtime/Notices'
    if licenses.exists(): shutil.copytree(licenses, staging/'Notices')
    if output.exists(): shutil.rmtree(output)
    output.parent.mkdir(parents=True,exist_ok=True); shutil.move(staging, output)
    print(f'Runtime resources: {sum(f.stat().st_size for f in output.rglob("*") if f.is_file()) / 1048576:.1f} MiB uncompressed')

def main():
    parser=argparse.ArgumentParser(); parser.add_argument('--platform', choices=['macos','iphoneos','iphonesimulator','all'],default='all'); parser.add_argument('--libraries-only',action='store_true'); args=parser.parse_args()
    CACHE.mkdir(exist_ok=True)
    if args.platform != 'macos':
        installed=pathlib.Path('/Applications/Xcode.app/Contents/Developer')
        if not os.environ.get('DEVELOPER_DIR') and installed.is_dir(): os.environ['DEVELOPER_DIR']=str(installed)
        ready=subprocess.run(['xcodebuild','-checkFirstLaunchStatus'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        if ready.returncode:
            raise SystemExit('请先打开完整 Xcode，确认许可并完成首次组件安装，然后重试。')
        subprocess.run(['xcrun','--sdk','iphoneos','--show-sdk-path'],check=True,stdout=subprocess.DEVNULL)
    archives = {'ish':download('ish')}
    source=source_tree(archives['ish'])
    envdir=CACHE/'tools'; python=envdir/'bin/python3'
    if not python.exists(): run([sys.executable,'-m','venv',envdir])
    run([python,'-m','pip','install',*[k+'=='+v for k,v in VERSIONS['build_tools'].items()]])
    env=dict(os.environ); env['PATH']=str(envdir/'bin')+os.pathsep+env.get('PATH','')
    vdso=source/'vdso/arm64/meson.build'; text=vdso.read_text()
    original="vdso_compiler = [clang, '-target', 'aarch64-linux-gnu', '-fuse-ld=lld']"
    replacement=f"vdso_compiler = ['{python}', '-m', 'ziglang', 'cc', '-target', 'aarch64-linux-musl']"
    if original in text: vdso.write_text(text.replace(original,replacement))
    elif replacement not in text: raise RuntimeError('VDSO build patch no longer matches pinned source')
    platforms=['macos','iphoneos','iphonesimulator'] if args.platform == 'all' else [args.platform]
    slices=ROOT/'Runtime/Slices'; slices.mkdir(exist_ok=True)
    for platform in platforms:
        sdk='macosx' if platform == 'macos' else platform
        sdkpath=subprocess.check_output(['xcrun','--sdk',sdk,'--show-sdk-path'],text=True).strip()
        compiler=subprocess.check_output(['xcrun','--sdk',sdk,'--find','clang'],text=True).strip()
        target={'macos':'arm64-apple-macos14.0','iphoneos':'arm64-apple-ios17.0','iphonesimulator':'arm64-apple-ios17.0-simulator'}[platform]
        flags=['-target',target,'-isysroot',sdkpath]
        build=CACHE/('build-'+platform)
        setup=[envdir/'bin/meson','setup',build,source,'--buildtype=release','-Dguest_arch=arm64','-Djit=false','-Db_ndebug=true']
        cross=CACHE/(platform+'.ini')
        cross.write_text("[binaries]\nc = "+repr(compiler)+"\nar = '/usr/bin/ar'\nstrip = '/usr/bin/strip'\n[host_machine]\nsystem = 'darwin'\ncpu_family = 'aarch64'\ncpu = 'arm64'\nendian = 'little'\n[built-in options]\nc_args = "+repr(flags)+"\nc_link_args = "+repr(flags)+"\n")
        setup+=['--cross-file',cross]
        if build.exists(): setup+=['--reconfigure']
        run(setup,env=env)
        run([envdir/'bin/ninja','-C',build,'libish.a','libish_emu.a','libfakefs.a'],env=env)
        obj=build/'FAIsh.o'
        run([compiler,*flags,'-O2','-DGUEST_ARM64=1','-DENGINE_ASBESTOS=1','-I',ROOT/'Runtime/Bridge/include','-I',source,'-I',build,'-c',ROOT/'Runtime/Bridge/FAIsh.c','-o',obj])
        out=slices/platform; out.mkdir(exist_ok=True)
        run(['libtool','-static','-o',out/'libFAIsh.a',obj,build/'libish.a',build/'libish_emu.a',build/'libfakefs.a'])
        (out/'build.json').write_text(json.dumps({'platform':platform,'target':target,'sdk':sdkpath,'source_hashes':build_inputs(),'library_sha256':file_hash(out/'libFAIsh.a')},indent=2)+'\n')
    # XCFramework is a static library bundle. Assemble its documented Info.plist
    # format so the macOS validation slice also works without full Xcode.
    framework=ROOT/'Runtime/FAIsh.xcframework'
    if framework.exists(): shutil.rmtree(framework)
    framework.mkdir(); libraries=[]
    for platform in ['macos','iphoneos','iphonesimulator']:
        lib=slices/platform/'libFAIsh.a'
        if not lib.exists(): continue
        identifier={'macos':'macos-arm64','iphoneos':'ios-arm64','iphonesimulator':'ios-arm64-simulator'}[platform]
        dest=framework/identifier; (dest/'Headers').mkdir(parents=True)
        shutil.copy2(lib,dest/'libFAIsh.a'); shutil.copy2(ROOT/'Runtime/Bridge/include/FAIsh.h',dest/'Headers/FAIsh.h')
        manifest=slices/platform/'build.json'
        if manifest.exists(): shutil.copy2(manifest,dest/'build.json')
        (dest/'Headers/module.modulemap').write_text('module FAIsh { header "FAIsh.h" export * }\n')
        entry={'LibraryIdentifier':identifier,'LibraryPath':'libFAIsh.a','HeadersPath':'Headers','SupportedArchitectures':['arm64'],'SupportedPlatform':'macos' if platform=='macos' else 'ios'}
        if platform=='iphonesimulator': entry['SupportedPlatformVariant']='simulator'
        libraries.append(entry)
    (framework/'Info.plist').write_bytes(plistlib.dumps({'CFBundlePackageType':'XFWK','XCFrameworkFormatVersion':'1.0','AvailableLibraries':libraries}))
    notices=ROOT/'Runtime/Notices'; notices.mkdir(exist_ok=True)
    for name in ['LICENSE.md','LICENSE.IOS']:
        shutil.copy2(source/name,notices/('ish-'+name))
    if not args.libraries_only:
        fake_root(download('alpine'),download('codex'))
    os.utime(ROOT/'Package.swift',None)
    print('Prepared:', ', '.join(x['LibraryIdentifier'] for x in libraries))
if __name__ == '__main__': main()
