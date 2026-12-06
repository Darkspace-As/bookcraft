"""Build/check original EPUB footnote and image preservation fixtures for CI."""
import sys
import zipfile
from pathlib import Path
from xml.etree import ElementTree as ET

HTML = "{http://www.w3.org/1999/xhtml}"
OPF = "{http://www.idpf.org/2007/opf}"
OPS = "{http://www.idpf.org/2007/ops}"
SVG = b'<svg xmlns="http://www.w3.org/2000/svg" width="28" height="24" viewBox="0 0 28 24"><rect x="1" y="1" width="26" height="18" rx="4" fill="#dddddd"/><path d="M8 18L8 23L15 18" fill="#dddddd"/></svg>'


def read(path):
    with zipfile.ZipFile(path) as archive:
        assert archive.testzip() is None
        return {name: archive.read(name) for name in archive.namelist()}


def make(source, destination):
    files = read(source)
    chapter = 'EPUB/c1.xhtml'
    xml = files[chapter].decode('utf-8')
    assert '</body>' in xml
    note = ('<p xmlns:epub="http://www.idpf.org/2007/ops">原创段评示例'
            '<a id="bc-note-ref" epub:type="noteref" href="#bc-note">'
            '<img src="bubble.svg" alt="段评"/></a></p>'
            '<aside xmlns:epub="http://www.idpf.org/2007/ops" id="bc-note" epub:type="footnote">'
            '<p>这是一条原创脚注。<a href="#bc-note-ref">返回正文</a></p></aside>')
    files[chapter] = xml.replace('</body>', note + '</body>').encode('utf-8')
    files['EPUB/bubble.svg'] = SVG
    opf = files['EPUB/book.opf'].decode('utf-8')
    assert '</manifest>' in opf
    files['EPUB/book.opf'] = opf.replace('</manifest>', '<item id="bc-bubble" href="bubble.svg" media-type="image/svg+xml"/></manifest>').encode('utf-8')
    with zipfile.ZipFile(destination, 'x') as archive:
        archive.writestr('mimetype', files.pop('mimetype'), compress_type=zipfile.ZIP_STORED)
        for name, data in sorted(files.items()):
            archive.writestr(name, data, compress_type=zipfile.ZIP_DEFLATED)


def verify(source, destination):
    original, result = read(source), read(destination)
    assert original['EPUB/bubble.svg'] == result['EPUB/bubble.svg'] == SVG
    assert original['EPUB/nav.xhtml'] == result['EPUB/nav.xhtml']
    a = ET.fromstring(original['EPUB/c1.xhtml']).find(HTML + 'body')
    b = ET.fromstring(result['EPUB/c1.xhtml']).find(HTML + 'body')
    assert a is not None and b is not None
    assert ET.tostring(a) == ET.tostring(b), 'Original body modified'
    ref = b.find('.//' + HTML + 'a[@id="bc-note-ref"]')
    aside = b.find('.//' + HTML + 'aside[@id="bc-note"]')
    assert ref is not None and aside is not None
    assert ref.attrib['href'] == '#bc-note' and ref.attrib[OPS + 'type'] == 'noteref'
    assert aside.find('.//' + HTML + 'a').attrib['href'] == '#bc-note-ref'
    assert any(item.attrib.get('href') == 'bubble.svg' for item in ET.fromstring(result['EPUB/book.opf']).find(OPF + 'manifest'))
    print('Original body, navigation, SVG, footnote and backlink preserved.')


if __name__ == '__main__':
    command, source, destination = sys.argv[1:]
    {'make': make, 'verify': verify}[command](Path(source), Path(destination))
