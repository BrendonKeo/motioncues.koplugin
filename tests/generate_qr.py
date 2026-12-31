"""Generate and verify the offline phyphox QR asset (development-only).
Uses system libqrencode/libzbar and Pillow, not needed on Kobo.
"""
import ctypes as C
import ctypes.util
from pathlib import Path
from PIL import Image

URL = "https://phyphox.org/download/"
DEST = Path(__file__).resolve().parents[1] / "motioncues.koplugin" / "phyphox-download.png"
class QRCode(C.Structure):
    _fields_ = [("version", C.c_int), ("width", C.c_int),
                ("data", C.POINTER(C.c_ubyte))]
qr = C.CDLL(ctypes.util.find_library("qrencode"))
qr.QRcode_encodeString8bit.argtypes = [C.c_char_p, C.c_int, C.c_int]
qr.QRcode_encodeString8bit.restype = C.POINTER(QRCode)
qr.QRcode_free.argtypes = [C.POINTER(QRCode)]
encoded = qr.QRcode_encodeString8bit(URL.encode(), 0, 3)  # automatic version, error correction H
assert encoded
try:
    code = encoded.contents
    n, border, scale = code.width, 6, 20
    im = Image.new("1", (n + border * 2, n + border * 2), 1)
    for y in range(n):
        for x in range(n):
            if code.data[y*n+x] & 1:
                im.putpixel((x+border,y+border), 0)
    im = im.resize((im.width*scale,im.height*scale), Image.Resampling.NEAREST)
    im.save(DEST, optimize=True)
finally:
    qr.QRcode_free(encoded)

# Independently decode the actual packaged image with zbar, including its
# quiet zone. This verifies both the image and the exact destination.
z = C.CDLL(ctypes.util.find_library("zbar"))
z.zbar_image_scanner_create.restype=C.c_void_p
z.zbar_image_scanner_destroy.argtypes=[C.c_void_p]
z.zbar_image_create.restype=C.c_void_p
z.zbar_image_destroy.argtypes=[C.c_void_p]
z.zbar_image_set_format.argtypes=[C.c_void_p,C.c_ulong]
z.zbar_image_set_size.argtypes=[C.c_void_p,C.c_uint,C.c_uint]
z.zbar_image_set_data.argtypes=[C.c_void_p,C.c_void_p,C.c_ulong,C.c_void_p]
z.zbar_scan_image.argtypes=[C.c_void_p,C.c_void_p]
z.zbar_image_first_symbol.argtypes=[C.c_void_p]
z.zbar_image_first_symbol.restype=C.c_void_p
z.zbar_symbol_get_data.argtypes=[C.c_void_p]
z.zbar_symbol_get_data.restype=C.c_char_p
z.zbar_symbol_get_type.argtypes=[C.c_void_p]
gray=Image.open(DEST).convert("L")
buffer=C.create_string_buffer(gray.tobytes())
scanner=z.zbar_image_scanner_create()
image=z.zbar_image_create()
try:
    z.zbar_image_set_format(image,int.from_bytes(b"Y800","little"))
    z.zbar_image_set_size(image,gray.width,gray.height)
    z.zbar_image_set_data(image,C.cast(buffer,C.c_void_p),gray.width*gray.height,None)
    assert z.zbar_scan_image(scanner,image)>0
    symbol=z.zbar_image_first_symbol(image)
    assert symbol and z.zbar_symbol_get_type(symbol)==64
    assert z.zbar_symbol_get_data(symbol).decode()==URL
    print(f"PASS: {DEST.name} ({gray.width}x{gray.height}) decodes to {URL}")
finally:
    z.zbar_image_destroy(image)
    z.zbar_image_scanner_destroy(scanner)
