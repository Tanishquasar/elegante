# Finder saves whether your own windows show a tab bar into the disk image, and
# the artwork is sized for a window without one. This points that setting at
# "false" inside the saved window record, leaving the record's length alone.
import plistlib, struct, sys

path = sys.argv[1]
data = bytearray(open(path, 'rb').read())
at = data.find(b'bwspblob')
if at < 0:
    sys.exit('no window settings in ' + path)
start = at + 12
length = struct.unpack('>I', data[at + 8:start])[0]
record = data[start:start + length]

offset_size, ref_size, count, top, table = struct.unpack('>6xBBQQQ', record[-32:])
def offset(i):
    return int.from_bytes(record[table + i * offset_size:table + (i + 1) * offset_size], 'big')

here = offset(top)
size = record[here] & 0x0F
here += 1
if size == 15:  # the count follows as its own integer
    width = 1 << (record[here] & 0x0F)
    size = int.from_bytes(record[here + 1:here + 1 + width], 'big')
    here += 1 + width
refs = [here + i * ref_size for i in range(size * 2)]
def ref(i):
    return int.from_bytes(record[refs[i]:refs[i] + ref_size], 'big')
def name(i):
    o = offset(ref(i))
    n = record[o] & 0x0F
    if n == 15:
        width = 1 << (record[o + 1] & 0x0F)
        n = int.from_bytes(record[o + 2:o + 2 + width], 'big')
        o += 1 + width
    return bytes(record[o + 1:o + 1 + n]).decode()

keys = {name(i): i for i in range(size)}
false = next(ref(size + i) for i in range(size) if record[offset(ref(size + i))] == 0x08)
for key in ('ShowTabView', 'ShowPathbar'):
    if key in keys:
        value = refs[size + keys[key]]
        record[value:value + ref_size] = false.to_bytes(ref_size, 'big')
assert plistlib.loads(bytes(record)).get('ShowTabView', False) is False
data[start:start + length] = record
open(path, 'wb').write(data)
