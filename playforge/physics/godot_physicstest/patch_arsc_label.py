import struct, sys, zipfile

def read_len_utf8(buf, pos):
    # First: UTF-16 char length (1 or 2 bytes)
    b0 = buf[pos]
    pos += 1
    if b0 & 0x80:
        b1 = buf[pos]
        pos += 1
        u16_len = ((b0 & 0x7F) << 8) | b1
    else:
        u16_len = b0
    # Second: UTF-8 byte length (1 or 2 bytes)
    b0 = buf[pos]
    pos += 1
    if b0 & 0x80:
        b1 = buf[pos]
        pos += 1
        u8_len = ((b0 & 0x7F) << 8) | b1
    else:
        u8_len = b0
    return u16_len, u8_len, pos

def encode_len_utf8(val):
    if val < 0x80:
        return bytes([val])
    return bytes([0x80 | ((val >> 8) & 0x7F), val & 0xFF])

def read_len_utf16(buf, pos):
    w0 = struct.unpack_from('<H', buf, pos)[0]
    pos += 2
    if w0 & 0x8000:
        w1 = struct.unpack_from('<H', buf, pos)[0]
        pos += 2
        return ((w0 & 0x7FFF) << 16) | w1, pos
    return w0, pos

def encode_len_utf16(val):
    if val < 0x8000:
        return struct.pack('<H', val)
    return struct.pack('<HH', 0x8000 | ((val >> 16) & 0x7FFF), val & 0xFFFF)

def patch_arsc_bytes(data: bytes, new_label: str) -> tuple[bytes, int]:
    # ResTable_header: type(2)=0x0002, headerSize(2)=12, size(4), packageCount(4)
    tbl_type, tbl_hdr_sz, tbl_size, pkg_cnt = struct.unpack_from('<HHII', data, 0)
    if tbl_type != 0x0002:
        raise ValueError(f'Not a ResTable (type=0x{tbl_type:04x})')

    # Next chunk at offset tbl_hdr_sz is global ResStringPool_header (type=0x0001)
    sp_off = tbl_hdr_sz
    sp_type, sp_hdr_sz, sp_size, str_cnt, style_cnt, flags, str_start, styles_start = struct.unpack_from('<HHIIIIII', data, sp_off)
    if sp_type != 0x0001:
        raise ValueError(f'Expected StringPool at {sp_off}, got 0x{sp_type:04x}')
    is_utf8 = bool(flags & (1 << 8))

    # Read string offsets
    offsets = list(struct.unpack_from(f'<{str_cnt}I', data, sp_off + sp_hdr_sz))
    str_data_base = sp_off + str_start
    str_data_end = sp_off + (styles_start if style_cnt > 0 else sp_size)

    # Decode all strings and replace godot-project-name*
    strings = []
    replaced = 0
    for i, rel in enumerate(offsets):
        p = str_data_base + rel
        if is_utf8:
            _, u8_len, p2 = read_len_utf8(data, p)
            s = data[p2:p2 + u8_len].decode('utf-8')
        else:
            u16_len, p2 = read_len_utf16(data, p)
            s = data[p2:p2 + u16_len * 2].decode('utf-16-le')
        if s == 'godot-project-name' or s.startswith('godot-project-name-'):
            s = new_label
            replaced += 1
        strings.append(s)

    # Rebuild string data block
    new_offsets = []
    chunks = bytearray()
    for s in strings:
        new_offsets.append(len(chunks))
        if is_utf8:
            u8 = s.encode('utf-8')
            u16_len = len(s.encode('utf-16-le')) // 2
            chunks += encode_len_utf8(u16_len)
            chunks += encode_len_utf8(len(u8))
            chunks += u8
            chunks += b'\x00'
        else:
            u16 = s.encode('utf-16-le')
            chunks += encode_len_utf16(len(u16) // 2)
            chunks += u16
            chunks += b'\x00\x00'

    # Pad string data to 4-byte boundary
    while len(chunks) % 4 != 0:
        chunks += b'\x00'

    # Preserve style offset table + style data verbatim if present
    style_offsets_bytes = data[sp_off + sp_hdr_sz + str_cnt * 4 : sp_off + str_start]
    styles_data_bytes = data[str_data_end : sp_off + sp_size] if style_cnt > 0 else b''
    new_styles_start = (str_start + len(chunks)) if style_cnt > 0 else 0
    new_sp_size = str_start + len(chunks) + len(styles_data_bytes)
    delta = new_sp_size - sp_size

    new_sp_hdr = struct.pack('<HHIIIIII', sp_type, sp_hdr_sz, new_sp_size, str_cnt, style_cnt, flags, str_start, new_styles_start)
    new_offsets_bytes = struct.pack(f'<{str_cnt}I', *new_offsets)
    new_tbl_hdr = struct.pack('<HHII', tbl_type, tbl_hdr_sz, tbl_size + delta, pkg_cnt)

    out = bytearray()
    out += new_tbl_hdr
    out += new_sp_hdr
    out += new_offsets_bytes
    out += style_offsets_bytes
    out += chunks
    out += styles_data_bytes
    out += data[sp_off + sp_size:]
    return bytes(out), replaced

def patch_manifest_version_code(axml: bytes, new_vc: int) -> tuple[bytes, int]:
    # Binary AXML (ResXMLTree): find ResXMLTree_resourceMap (0x0180) to get string idx for android:versionCode (0x0101021b),
    # then patch every ResXMLTree_attribute in ResXMLTree_startElement (0x0102) whose name_idx matches.
    if len(axml) < 8:
        return axml, 0
    buf = bytearray(axml)
    pos = 8
    vc_name_idx = -1
    patched = 0
    while pos + 8 <= len(buf):
        ctype, chdr, csize = struct.unpack_from('<HHI', buf, pos)
        if csize < 8 or pos + csize > len(buf):
            break
        if ctype == 0x0180:  # RES_XML_RESOURCE_MAP_TYPE
            cnt = (csize - chdr) // 4
            rids = struct.unpack_from(f'<{cnt}I', buf, pos + chdr)
            for idx, rid in enumerate(rids):
                if rid == 0x0101021B:  # android:versionCode
                    vc_name_idx = idx
                    break
        elif ctype == 0x0102 and vc_name_idx >= 0:  # RES_XML_START_ELEMENT_TYPE
            # Header (16B) + attrExt: ns(4), name(4), attrStart(2), attrSize(2), attrCount(2), idIdx(2), classIdx(2), styleIdx(2)
            ext_off = pos + chdr
            attr_start, attr_size, attr_cnt = struct.unpack_from('<HHH', buf, ext_off + 8)
            a_base = ext_off + attr_start
            for i in range(attr_cnt):
                ao = a_base + i * attr_size
                _, name_idx, _, _, _, data_type, _ = struct.unpack_from('<IIIHBBI', buf, ao)
                if name_idx == vc_name_idx and data_type in (0x10, 0x11):  # TYPE_INT_DEC / TYPE_INT_HEX
                    struct.pack_into('<I', buf, ao + 16, new_vc)
                    patched += 1
        pos += csize
    return bytes(buf), patched

def main():
    if len(sys.argv) not in (3, 4):
        print('Usage: patch_arsc_label.py <work.apk> <AppLabel> [VersionCode]')
        sys.exit(2)
    apk_path, label = sys.argv[1], sys.argv[2]
    new_vc = int(sys.argv[3]) if len(sys.argv) == 4 and sys.argv[3] else 0
    with zipfile.ZipFile(apk_path, 'r') as zin:
        raw = zin.read('resources.arsc')
        raw_mf = zin.read('AndroidManifest.xml') if new_vc > 0 else None
    patched, count = patch_arsc_bytes(raw, label)
    if count == 0:
        print(f'[WARN] No godot-project-name strings found in {apk_path}')
    patched_mf, vc_cnt = (patch_manifest_version_code(raw_mf, new_vc) if raw_mf is not None else (None, 0))
    # Rewrite APK keeping exact compression types, forcing resources.arsc to ZIP_STORED (required on Android API 30+)
    tmp_path = apk_path + '.arsc_tmp'
    with zipfile.ZipFile(apk_path, 'r') as zin, zipfile.ZipFile(tmp_path, 'w') as zout:
        for item in zin.infolist():
            if item.filename == 'resources.arsc':
                zi = zipfile.ZipInfo('resources.arsc', date_time=item.date_time)
                zi.compress_type = zipfile.ZIP_STORED
                zout.writestr(zi, patched)
            elif item.filename == 'AndroidManifest.xml' and patched_mf is not None:
                zi = zipfile.ZipInfo('AndroidManifest.xml', date_time=item.date_time)
                zi.compress_type = item.compress_type
                zi.external_attr = item.external_attr
                zout.writestr(zi, patched_mf)
            else:
                zi = zipfile.ZipInfo(item.filename, date_time=item.date_time)
                zi.compress_type = item.compress_type
                zi.external_attr = item.external_attr
                zout.writestr(zi, zin.read(item.filename))
    import os
    os.replace(tmp_path, apk_path)
    vc_msg = f', versionCode={new_vc} (patched={vc_cnt})' if new_vc > 0 else ''
    print(f'[ARSC_PATCH] label="{label}" replaced={count} strings{vc_msg} (resources.arsc {len(raw)} -> {len(patched)} B, ZIP_STORED)')

if __name__ == '__main__':
    main()
