"""Sign the immutable DMG and a single-version, signed Sparkle feed.

Run only in a clean release workspace. Reads a dedicated Sparkle key from
stdin in CI, or from an explicitly named macOS Keychain account locally.
"""
import argparse
import base64
import hashlib
import html
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from email.utils import formatdate


def require(condition, message):
    if not condition:
        raise ValueError(message)


def metadata():
    with open('Info.plist', 'rb') as file:
        app = plistlib.load(file)
    version = app['CFBundleShortVersionString']
    build = app['CFBundleVersion']
    require(re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version), 'Not a stable version')
    require(re.fullmatch(r'[1-9][0-9]*', build), 'Invalid build counter')
    require(app['CFBundleIdentifier']=='com.sketchdesk.mac', 'Unexpected bundle ID')
    require(json.loads(Path('package.json').read_text())['version']==version, 'Version mismatch')
    return version, build, app['CFBundleIdentifier'], app['LSMinimumSystemVersion']


def make_feed(archive, repository, signature, notes):
    version, build, bundle, minimum = metadata()
    require(re.fullmatch(r'[A-Za-z0-9-]+/[A-Za-z0-9_.-]+',repository), 'Invalid repository')
    require(archive.name == f'Excalidraw-{version}.dmg', 'Incorrect DMG name')
    require(len(base64.b64decode(signature,validate=True)) == 64, 'Invalid signature')
    namespace = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
    ET.register_namespace('sparkle',namespace)
    sp = '{'+namespace+'}'
    root=ET.Element('rss',version='2.0')
    channel=ET.SubElement(root,'channel')
    ET.SubElement(channel,'title').text='Excalidraw 独立 Mac 客户端'
    ET.SubElement(channel,sp+'bundleIdentifier').text=bundle
    item=ET.SubElement(channel,'item')
    ET.SubElement(item,'title').text='Excalidraw '+version
    ET.SubElement(item,'pubDate').text=formatdate(usegmt=True)
    ET.SubElement(item,sp+'version').text=build
    ET.SubElement(item,sp+'shortVersionString').text=version
    ET.SubElement(item,sp+'minimumSystemVersion').text=minimum
    # Render as plain text inside HTML, allowing only specific upstream links.
    text=html.escape(notes.strip())
    text=re.sub(r'\[([^\]\n]+)\]\((https://(?:github\.com/excalidraw/excalidraw|www\.npmjs\.com/package/@excalidraw/excalidraw)/[A-Za-z0-9./_-]+)\)',
                r'<a href="\2">\1</a>',text)
    ET.SubElement(item,'description').text='<p>'+text.replace('\n','<br>')+'</p>'
    url=f'https://github.com/{repository}/releases/download/v{version}/{archive.name}'
    ET.SubElement(item,'enclosure',{'url':url,sp+'edSignature':signature,
                                  'length':str(archive.stat().st_size),'type':'application/octet-stream'})
    ET.indent(root)
    return ET.tostring(root,encoding='utf-8',xml_declaration=True)


def sign(folder,repo,account):
    version,_,_,_=metadata()
    archive=folder/f'Excalidraw-{version}.dmg'
    feed=folder/'appcast.xml'
    require(archive.is_file() and not archive.is_symlink() and archive.stat().st_size>0,'Expected DMG missing')
    require(not feed.exists() and not feed.is_symlink(), 'Use a fresh output directory')
    if account:
        key=None
        mode=['--account',account]
    else:
        key=sys.stdin.buffer.read(1024).strip()
        require(len(base64.b64decode(key,validate=True))==32,'Expected a dedicated Sparkle 2 private key on stdin')
        mode=['--ed-key-file','-']
    public=os.environ['SPARKLE_PUBLIC_KEY']
    require(len(base64.b64decode(public,validate=True))==32,'Invalid public key')
    def tool(*args):
        return subprocess.check_output(['build/Sparkle/bin/sign_update',*mode,*args],
            input=key,env={k:v for k,v in os.environ.items() if k not in ('SPARKLE_PRIVATE_KEY','GH_TOKEN','GITHUB_TOKEN')}).decode().strip()
    signature=tool('-p',archive)
    tool('--verify',archive,signature)
    # Verify the DMG against the public key shipped to clients, independently
    # of the signing tool. Fail before publishing if a secret has been rotated.
    subprocess.run(['node','Tools/verify-update.mjs',str(archive),signature],check=True)
    feed.write_bytes(make_feed(archive,repo,signature,Path('RELEASE_NOTES.md').read_text()))
    tool(feed)
    tool('--verify',feed)
    ET.parse(feed)
    checksums=folder/'SHA256SUMS'
    checksums.write_text(''.join(hashlib.sha256(f.read_bytes()).hexdigest()+'  '+f.name+'\n' for f in (archive,feed)))
    print('Verified update archive and signed feed for',repo,'v'+version)


if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('directory',type=Path)
    parser.add_argument('--repository',required=True)
    parser.add_argument('--account',help='Use this dedicated Sparkle keychain account instead of stdin')
    args=parser.parse_args()
    sign(args.directory,args.repository,args.account)
