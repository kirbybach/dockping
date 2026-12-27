"""Build a Finder drag-install image from an already signed DockPing.app on macOS."""
import datetime
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from ds_store import DSStore
from mac_alias import bookmark as bm
from mac_alias.alias import Alias, TargetInfo, VolumeInfo, mac_epoch

try:
    from biplist import Data
except ImportError:
    Data = bytes

def run(*args):
    subprocess.run(args, check=True)

def layout(store, volume_date, picture_date, parent, picture):
    # Alias paths must point inside the image, never at the build machine.
    volume = VolumeInfo(b'DockPing', volume_date, b'H+', 0, 0, bytes(2),
                        posix_path=b'/Volumes/DockPing')
    target = TargetInfo(0, b'sky.png', parent, picture, picture_date, bytes(4), bytes(4),
                        folder_name=b'.background', cnid_path=[parent],
                        carbon_path=b'DockPing:.background:\x00sky.png',
                        posix_path=b'/.background/sky.png')
    alias = Alias(volume=volume, target=target).to_bytes()
    bookmark = bm.Bookmark([(1, {bm.kBookmarkAliasData: bm.Data(alias)})])
    with DSStore.open(str(store), 'w+') as db:
        db['.']['vSrn'] = ('long', 1)
        db['.']['icvl'] = (b'type', b'icnv')
        db['.']['bwsp'] = dict(WindowBounds='{{180, 160}, {660, 476}}',
            SidebarWidth=0, ShowToolbar=False, ShowSidebar=False, ShowStatusBar=False, ShowTabView=False,
            ShowPathbar=False, ContainerShowSidebar=False, PreviewPaneVisibility=False)
        db['.']['pBBk'] = bookmark
        db['.']['icvp'] = dict(viewOptionsVersion=1, backgroundType=2,
            backgroundColorRed=1., backgroundColorGreen=1., backgroundColorBlue=1.,
            backgroundImageAlias=Data(alias), arrangeBy='none', showIconPreview=True,
            showItemInfo=False, labelOnBottom=True, textSize=14., iconSize=108.,
            gridOffsetX=0., gridOffsetY=0., gridSpacing=100.,
            scrollPositionX=0., scrollPositionY=0.)
        db['DockPing.app']['Iloc'] = (165, 201)
        db['Applications']['Iloc'] = (495, 201)
    # macOS distinguishes an alias-backed bookmark (alis) from a URL bookmark (book).
    data = store.read_bytes()
    encoded = bookmark.to_bytes()
    if data.count(encoded) != 1:
        raise ValueError('Missing Finder background bookmark')
    store.write_bytes(data.replace(encoded, b'alis' + encoded[4:]))
    return alias

def build_image(app, output, tmp):
    """Lay out and verify the disk image for an already verified app bundle."""
    root = tmp/'volume'
    (root/'.background').mkdir(parents=True)
    run('ditto', app, root/'DockPing.app')
    (root/'Applications').symlink_to('/Applications')
    run('xcrun', 'swiftc', '-module-cache-path', tmp/'modules',
        Path(__file__).with_name('Installer.swift'), '-o', tmp/'draw')
    run(tmp/'draw', root/'.background/sky.png')
    # makehybrid builds HFS+ without mounting a temporary volume. Reserve
    # a fixed-length alias, then fill it with the actual HFS+ file IDs.
    store = root/'.DS_Store'
    placeholder = layout(store, mac_epoch, mac_epoch, 0, 0)
    raw = tmp/'layout.dmg'
    run('hdiutil', 'makehybrid', '-hfs', '-hfs-openfolder', root,
        '-hfs-volume-name', 'DockPing', '-o', raw, root)
    image = raw.read_bytes()
    start = struct.unpack_from('>I', image, 1024+8)[0]*512
    header = start+1024
    if image[header:header+2] != b'H+' or image.count(placeholder) != 2:
        raise ValueError('Unexpected HFS+ layout')
    def date(pos):
        return mac_epoch + datetime.timedelta(seconds=struct.unpack_from('>I', image, pos)[0])
    key = b'\0\7' + 'sky.png'.encode('utf-16be') + b'\0\2'
    if image.count(key) != 1:
        raise ValueError('Missing background catalog entry')
    entry = image.index(key)
    parent = struct.unpack_from('>I', image, entry-4)[0]
    picture = struct.unpack_from('>I', image, entry+24)[0]
    # The HFS+ root catalog uses UTC. The header creation date uses local time.
    def catalog(name, kind, folder):
        key = struct.pack('>IH', folder, len(name)) + name.encode('utf-16be') + struct.pack('>H',kind)
        if image.count(key) != 1:
            raise ValueError(f'Unexpected catalog entry for {name}')
        return image.index(key) + len(key) - 2

    root_record = catalog('DockPing', 1, 1)
    actual = layout(tmp/'final.store', date(root_record+12), date(entry+28), parent, picture)
    # makehybrid adds an unused (-1,-1) Finder icon location to every file.
    # Omit that location from the signed bundle so strict codesign still passes.
    records = {root: 2}
    bundle = root/'DockPing.app'
    for file in [bundle] + sorted(bundle.rglob('*')):
        pos = catalog(file.name, 1 if file.is_dir() else 2, records[file.parent])
        records[file] = struct.unpack_from('>I', image, pos+8)[0]
        if image[pos+58:pos+62] == bytes.fromhex('ffffffff'):
            image = image[:pos+58] + bytes(4) + image[pos+62:]
    if len(actual) != len(placeholder):
        raise ValueError('Alias size changed')
    image = image.replace(placeholder, actual)
    for file in root.rglob('*'):
        if file.is_symlink():
            payload = os.readlink(file).encode()
        elif file.is_file():
            payload = file.read_bytes().replace(placeholder,actual)
        else:
            continue
        if payload not in image:
            raise ValueError(f'Missing image data for {file.name}')
    raw.write_bytes(image)
    run('hdiutil', 'convert', raw, '-format', 'UDZO', '-o', output)
    run('hdiutil', 'verify', output)

if __name__ == '__main__':
    app, destination = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory() as temp:
        run('codesign', '--verify', '--strict', '--deep', app.resolve())
        build_image(app.resolve(), destination.resolve(), Path(temp))
