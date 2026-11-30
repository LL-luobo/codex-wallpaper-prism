import { deflateRawSync } from 'node:zlib';

const WINDOWS_RESERVED_BASENAME_RE = /^(?:con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)/i;

const CRC32_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) !== 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[n] = c >>> 0;
  }
  return table;
})();

export function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) {
    c = CRC32_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

export function validateSafeRelPath(rawPath) {
  if (typeof rawPath !== 'string' || !rawPath.length) {
    throw new Error('ERR_PACK_UNSAFE_PATH: Empty archive path');
  }
  if (rawPath.includes('\0')) {
    throw new Error('ERR_PACK_UNSAFE_PATH: NUL byte in archive path');
  }
  const norm = rawPath.replace(/\\/g, '/');
  if (norm.startsWith('/') || /^[A-Za-z]:/.test(norm)) {
    throw new Error(`ERR_PACK_UNSAFE_PATH: Absolute archive path "${rawPath}" prohibited`);
  }
  const clean = [];
  for (const seg of norm.split('/')) {
    if (!seg || seg === '.') continue;
    if (seg === '..') {
      throw new Error(`ERR_PACK_PATH_TRAVERSAL: Parent traversal ".." prohibited ("${rawPath}")`);
    }
    if (WINDOWS_RESERVED_BASENAME_RE.test(seg)) {
      throw new Error(`ERR_PACK_RESERVED_NAME: Windows reserved path segment "${seg}" in "${rawPath}"`);
    }
    clean.push(seg);
  }
  if (clean.length === 0) {
    throw new Error(`ERR_PACK_UNSAFE_PATH: Path resolved to empty ("${rawPath}")`);
  }
  return clean.join('/');
}

function normalizeSortedEntries(entries) {
  const pairs = entries instanceof Map ? [...entries.entries()] : Object.entries(entries || {});
  const seenLower = new Set();
  const normalized = pairs.map(([p, content]) => {
    const safe = validateSafeRelPath(p);
    const lower = safe.toLowerCase();
    if (seenLower.has(lower)) {
      throw new Error(`ERR_PACK_CASE_COLLISION: Case-insensitive duplicate path "${safe}"`);
    }
    seenLower.add(lower);
    const buf = Buffer.isBuffer(content) ? content : Buffer.from(String(content), 'utf8');
    return [safe, buf];
  });
  normalized.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
  return normalized;
}

export function createDeterministicZip(entries) {
  const sorted = normalizeSortedEntries(entries);
  const DOS_TIME = 0x0000; // 00:00:00
  const DOS_DATE = 0x0021; // 1980-01-01
  const UTF8_FLAG = 0x0800;

  const localParts = [];
  const centralParts = [];
  let offset = 0;

  for (const [relPath, rawBuf] of sorted) {
    const nameBuf = Buffer.from(relPath, 'utf8');
    const checksum = crc32(rawBuf);
    const deflated = deflateRawSync(rawBuf, { level: 9 });
    const useDeflate = deflated.length < rawBuf.length;
    const method = useDeflate ? 8 : 0;
    const compBuf = useDeflate ? deflated : rawBuf;
    const mode = relPath.startsWith('bin/') || relPath.endsWith('.sh') ? 0o755 : 0o644;
    const externalAttr = ((0o100000 | mode) << 16) >>> 0;

    // Local File Header (30 bytes + filename)
    const lfh = Buffer.alloc(30);
    lfh.writeUInt32LE(0x04034b50, 0);
    lfh.writeUInt16LE(20, 4); // version needed to extract (2.0)
    lfh.writeUInt16LE(UTF8_FLAG, 6);
    lfh.writeUInt16LE(method, 8);
    lfh.writeUInt16LE(DOS_TIME, 10);
    lfh.writeUInt16LE(DOS_DATE, 12);
    lfh.writeUInt32LE(checksum, 14);
    lfh.writeUInt32LE(compBuf.length, 18);
    lfh.writeUInt32LE(rawBuf.length, 22);
    lfh.writeUInt16LE(nameBuf.length, 26);
    lfh.writeUInt16LE(0, 28); // extra field length

    localParts.push(lfh, nameBuf, compBuf);

    // Central Directory File Header (46 bytes + filename)
    const cdfh = Buffer.alloc(46);
    cdfh.writeUInt32LE(0x02014b50, 0);
    cdfh.writeUInt16LE((3 << 8) | 20, 4); // version made by: Unix (3) + 2.0
    cdfh.writeUInt16LE(20, 6); // version needed to extract
    cdfh.writeUInt16LE(UTF8_FLAG, 8);
    cdfh.writeUInt16LE(method, 10);
    cdfh.writeUInt16LE(DOS_TIME, 12);
    cdfh.writeUInt16LE(DOS_DATE, 14);
    cdfh.writeUInt32LE(checksum, 16);
    cdfh.writeUInt32LE(compBuf.length, 20);
    cdfh.writeUInt32LE(rawBuf.length, 24);
    cdfh.writeUInt16LE(nameBuf.length, 28);
    cdfh.writeUInt16LE(0, 30); // extra field length
    cdfh.writeUInt16LE(0, 32); // file comment length
    cdfh.writeUInt16LE(0, 34); // disk number start
    cdfh.writeUInt16LE(0, 36); // internal file attributes
    cdfh.writeUInt32LE(externalAttr, 38);
    cdfh.writeUInt32LE(offset, 42); // relative offset of local header

    centralParts.push(cdfh, nameBuf);
    offset += lfh.length + nameBuf.length + compBuf.length;
  }

  const centralDirBuf = Buffer.concat(centralParts);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(0, 4); // disk number
  eocd.writeUInt16LE(0, 6); // central dir start disk
  eocd.writeUInt16LE(sorted.length, 8);
  eocd.writeUInt16LE(sorted.length, 10);
  eocd.writeUInt32LE(centralDirBuf.length, 12);
  eocd.writeUInt32LE(offset, 16);
  eocd.writeUInt16LE(0, 20); // comment length

  return Buffer.concat([...localParts, centralDirBuf, eocd]);
}
