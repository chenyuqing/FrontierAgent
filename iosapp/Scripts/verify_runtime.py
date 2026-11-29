#!/usr/bin/env python3
"""Verify selected slices, source freshness, CLI hash, and fakefs before packaging."""
import argparse
import hashlib
import json
import pathlib
import plistlib
import sqlite3
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
PLATFORMS = {'macos': 'macos-arm64', 'iphoneos': 'ios-arm64', 'iphonesimulator': 'ios-arm64-simulator'}

def digest(path):
    value = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''): value.update(block)
    return value.hexdigest()

def require(condition, message):
    if not condition: raise ValueError(message)

def verify(platform):
    framework = ROOT / 'Runtime/FAIsh.xcframework'
    available = {x['LibraryIdentifier']: x for x in plistlib.loads((framework/'Info.plist').read_bytes())['AvailableLibraries']}
    selected = ['iphoneos', 'iphonesimulator'] if platform == 'all' else [platform]
    for selected_platform in selected:
        identifier = PLATFORMS[selected_platform]
        require(identifier in available, '缺少运行库：' + identifier)
        entry = available[identifier]
        require(entry['SupportedArchitectures'] == ['arm64'] and entry['SupportedPlatform'] == ('macos' if selected_platform == 'macos' else 'ios'), '运行库平台声明不符')
        require(entry.get('SupportedPlatformVariant') == ('simulator' if selected_platform == 'iphonesimulator' else None), '运行库设备类型不符')
        folder = framework / identifier
        manifest = json.loads((folder/'build.json').read_text())
        require(manifest['platform'] == selected_platform, '运行库构建记录不符')
        require(digest(folder/'libFAIsh.a') == manifest['library_sha256'], '运行库内容与构建记录不符')
        for name in ['Runtime/Bridge/FAIsh.c', 'Runtime/Bridge/include/FAIsh.h', 'Runtime/versions.json', 'Scripts/prepare_codex.py']:
            require(digest(ROOT/name) == manifest['source_hashes'].get(name), '运行库已过期，请重新编译：' + name)
        require(digest(folder/'Headers/FAIsh.h') == digest(ROOT/'Runtime/Bridge/include/FAIsh.h'), '运行库头文件不一致')
    versions = json.loads((ROOT/'Runtime/versions.json').read_text())
    runtime = ROOT/'Sources/FrontierCodex/Resources/Runtime'
    require(json.loads((runtime/'versions.json').read_text()) == versions, 'CLI 资源版本与当前配置不同')
    require(digest(runtime/'rootfs/data/usr/local/bin/codex') == versions['codex']['binary_sha256'], 'Codex 可执行文件哈希不符')
    with sqlite3.connect((runtime/'rootfs/meta.db').as_uri()+'?mode=ro', uri=True) as db:
        require(db.execute('PRAGMA quick_check').fetchone()[0] == 'ok', '运行文件系统元数据损坏')
        require(db.execute('SELECT COUNT(*) FROM paths WHERE path=?', (b'/usr/local/bin/codex',)).fetchone()[0] == 1, '运行文件系统缺少 Codex 路径')
    return ', '.join(PLATFORMS[x] for x in selected)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--platform', choices=[*PLATFORMS, 'all'], default='all')
    args = parser.parse_args()
    try: verified = verify(args.platform)
    except (OSError, KeyError, ValueError, sqlite3.Error, plistlib.InvalidFileException) as error:
        print('运行组件校验未通过：' + str(error), file=sys.stderr)
        print(f'请执行：python3 iosapp/Scripts/prepare_codex.py --platform {args.platform}', file=sys.stderr)
        return 2
    print('已验证运行库、构建来源、Codex 哈希与文件系统：' + verified)
    return 0

if __name__ == '__main__': sys.exit(main())
