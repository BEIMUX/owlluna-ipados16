"""Exercise the production Word reader with synthetic, non-private Office documents."""
from pathlib import Path
from tempfile import TemporaryDirectory
from struct import pack_into
import subprocess
from zipfile import ZipFile

root = Path(__file__).resolve().parents[1]
def binary(mini=False):
    # WordDocument in sectors 2..9, 1Table either as 10..17 or mini-sector zero.
    data = bytearray(512*19)
    data[:8] = bytes.fromhex('d0cf11e0a1b11ae1')
    def set32(offset, *values):
        pack_into('<'+'I'*len(values), data, offset, *values)
    end = 0xfffffffe
    pack_into('<HHH', data, 28, 0xfffe, 9, 6)
    set32(44, 1, 1)
    set32(60, 11, 1)
    set32(76, 0)
    set32(512, 0xfffffffd, end, *range(3,10),end,*range(11,18),end)
    def entry(index, name, start, length):
        at = 1024 + 128*index
        name = (name+'\0').encode('utf-16le')
        data[at:at+len(name)] = name
        pack_into('<HB',data,at+64,len(name),2)
        set32(at+116,start,length)
    entry(0,'Root Entry',10,64)
    entry(1,'WordDocument',2,4096)
    entry(2,'1Table',0 if mini else 10,64 if mini else 4096)
    if mini:
        set32(512+40,end,end)
        set32(512*12,end)
    w = 1536
    pack_into('<HH',data,w,0xa5ec,0xc1)
    pack_into('<H',data,w+10,0x200)
    first = b'Word '
    second = '中文\r笔记\r'.encode('utf-16le')
    data[w+600:w+605] = first
    data[w+900:w+900+len(second)] = second
    set32(w+76,11)
    set32(w+418,0,33)
    t = 11*512
    data[t] = 2
    set32(t+1,28,0,5,11)
    set32(t+19,0x40000000+1200)
    set32(t+27,900)
    return data

with TemporaryDirectory() as work:
    d = Path(work)
    with ZipFile(root/'OwlLunaTests/DocumentFixtures/lecture.docx') as f:
        (d/'content.xml').write_bytes(f.read('word/document.xml'))
    (d/'regular').write_bytes(binary())
    (d/'mini').write_bytes(binary(True))
    invalid = binary()
    pack_into('<I',invalid,512+8,2)
    (d/'cycle').write_bytes(invalid)
    protected = binary()
    pack_into('<H',protected,1536+10,0x300)
    (d/'protected').write_bytes(protected)
    (d/'main.swift').write_text(r'''
import Foundation
func read(_ name: String) throws -> Data { try Data(contentsOf: URL(fileURLWithPath: name)) }
for sample in ["regular","mini"] {
    let value = try OwlWordBody.binary(read(sample))
    precondition(value == "Word 中文\n笔记")
}
for sample in ["cycle","protected","content.xml"] {
    do { _ = try OwlWordBody.binary(read(sample)); fatalError("accepted invalid input") }
    catch is OwlWordBody.Failure {}
}
let xml = try String(contentsOfFile: "content.xml", encoding: .utf8)
let text = try OwlWordBody.xml(xml)
precondition(text.contains("第一课") && text.contains("数学") && text.contains("test 109"))
do { _ = try OwlWordBody.xml("<!DOCTYPE x><x/>"); fatalError() } catch is OwlWordBody.Failure {}
print("PASS DOC mixed text, small/regular streams, malformed and protected inputs, DOCX body")
''')
    subprocess.run(['swiftc','-swift-version','6',root/'OwlLuna/Library/OwlWordBody.swift',d/'main.swift','-o',d/'word'],check=True)
    subprocess.run([d/'word'],cwd=d,check=True)
