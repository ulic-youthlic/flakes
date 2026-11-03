//! Reads and writes the `_XSETTINGS_SETTINGS` property.
//!
//! The blob is a 12-byte header followed by `count` entries:
//!
//! ```text
//!  0      1            4              8                12
//! +------+------------+--------------+----------------+=========
//! | byte |  unused    | serial (u32) |  count (u32)   | entries
//! | order|   3 bytes  |              |                |  x count
//! +------+------------+--------------+----------------+=========
//!    0 = LSBFirst                        number of entries
//!    1 = MSBFirst                        that follow
//! ```
//!
//! Every integer in the blob, including those inside entries, uses the byte
//! order that the first byte selects.

use crate::error::{Error, Result};

/// The kind byte that starts an entry.
///
/// Parsing refuses the COLOR kind (2), because this type can't write it back
/// intact.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
enum Kind {
    Integer = 0,
    Text = 1,
}

impl TryFrom<u8> for Kind {
    type Error = Error;

    fn try_from(byte: u8) -> Result<Self> {
        match byte {
            0 => Ok(Self::Integer),
            1 => Ok(Self::Text),
            _ => Err(Error::MalformedProperty),
        }
    }
}

impl From<Kind> for u8 {
    fn from(kind: Kind) -> Self {
        kind as u8
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ByteOrder {
    Little,
    Big,
}

impl ByteOrder {
    fn from_flag(flag: u8) -> Self {
        if flag == 0 { Self::Little } else { Self::Big }
    }

    fn flag(self) -> u8 {
        match self {
            Self::Little => 0,
            Self::Big => 1,
        }
    }

    fn decode_u16(self, bytes: [u8; 2]) -> u16 {
        match self {
            Self::Little => u16::from_le_bytes(bytes),
            Self::Big => u16::from_be_bytes(bytes),
        }
    }

    fn decode_u32(self, bytes: [u8; 4]) -> u32 {
        match self {
            Self::Little => u32::from_le_bytes(bytes),
            Self::Big => u32::from_be_bytes(bytes),
        }
    }

    fn encode_u16(self, value: u16) -> [u8; 2] {
        match self {
            Self::Little => value.to_le_bytes(),
            Self::Big => value.to_be_bytes(),
        }
    }

    fn encode_u32(self, value: u32) -> [u8; 4] {
        match self {
            Self::Little => value.to_le_bytes(),
            Self::Big => value.to_be_bytes(),
        }
    }
}

/// Zero bytes needed to round a field of `len` bytes up to four.
#[inline]
fn pad4(len: usize) -> usize {
    len.next_multiple_of(4) - len
}

/// A front-to-back cursor over a property blob. Reading past the end is an
/// error.
struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    fn new(blob: &'a [u8]) -> Self {
        Self { rest: blob }
    }

    fn take(&mut self, len: usize) -> Result<&'a [u8]> {
        let rest: &'a [u8] = self.rest;
        let (head, tail) = rest.split_at_checked(len).ok_or(Error::MalformedProperty)?;
        self.rest = tail;
        Ok(head)
    }

    fn array<const N: usize>(&mut self) -> Result<[u8; N]> {
        let rest: &'a [u8] = self.rest;
        let (head, tail) = rest
            .split_first_chunk::<N>()
            .ok_or(Error::MalformedProperty)?;
        self.rest = tail;
        Ok(*head)
    }

    fn u8(&mut self) -> Result<u8> {
        Ok(self.array::<1>()?[0])
    }

    fn u16(&mut self, order: ByteOrder) -> Result<u16> {
        Ok(order.decode_u16(self.array()?))
    }

    fn u32(&mut self, order: ByteOrder) -> Result<u32> {
        Ok(order.decode_u32(self.array()?))
    }

    fn skip(&mut self, len: usize) -> Result<()> {
        self.take(len).map(drop)
    }

    /// Consume a UTF-8 string of `len` bytes plus the padding after it.
    ///
    /// Fails on invalid UTF-8, because a lossy decode would write other
    /// clients' settings back altered.
    fn text(&mut self, len: usize) -> Result<String> {
        let bytes = self.take(len)?;
        self.skip(pad4(len))?;
        str::from_utf8(bytes)
            .map(str::to_owned)
            .map_err(|_| Error::MalformedProperty)
    }
}

/// One setting, laid out in the blob as:
///
/// ```text
///  0        1        2         4                4+n      +4         +8
/// +--------+--------+---------+================+--------+----------+========
/// |  kind  | unused | n       |  name (n bytes)| padding|  serial  |  value
/// |   u8   |   u8   |  u16    |  utf8          | pad4(n)|   u32    |   ...
/// +--------+--------+---------+================+--------+----------+========
///                                                          (per-entry
///                                                           change serial)
/// ```
#[derive(Debug)]
struct Entry {
    name: String,
    value: Value,
}

impl Entry {
    fn read(reader: &mut Reader<'_>, order: ByteOrder) -> Result<Self> {
        let kind = Kind::try_from(reader.u8()?)?;
        reader.skip(1)?; // unused

        let name_len = reader.u16(order)? as usize;
        let name = reader.text(name_len)?;

        // The entry's change serial is dropped, because `write` stamps every
        // entry with the blob's new serial. Qt applies a value only when its
        // entry serial increases.
        reader.u32(order)?;

        Ok(Self {
            name,
            value: Value::read(reader, order, kind)?,
        })
    }

    fn write(&self, out: &mut Vec<u8>, order: ByteOrder, serial: u32) {
        out.push(self.value.kind().into());
        out.push(0); // unused
        out.extend_from_slice(&order.encode_u16(self.name.len() as u16));
        out.extend_from_slice(self.name.as_bytes());
        out.resize(out.len() + pad4(self.name.len()), 0);
        out.extend_from_slice(&order.encode_u32(serial));

        match &self.value {
            Value::Integer(value) => out.extend_from_slice(&order.encode_u32(*value as u32)),
            Value::Text(text) => {
                out.extend_from_slice(&order.encode_u32(text.len() as u32));
                out.extend_from_slice(text.as_bytes());
                out.resize(out.len() + pad4(text.len()), 0);
            }
        }
    }
}

/// The payload after an entry's serial, laid out by the entry's kind:
///
/// ```text
/// Integer (kind 0)
/// +------------------+
/// |      i32  (4)    |          raw 32-bit value, no padding
/// +------------------+
///
/// Text (kind 1)
///  0              4                4+m      +4
/// +---------------+================+--------+
/// |   m  (u32)    |  utf8 (m bytes)| padding|
/// +---------------+================+--------+
///   length prefix                   pad4(m)
/// ```
#[derive(Debug)]
pub(crate) enum Value {
    Integer(i32),
    Text(String),
}

impl Value {
    fn read(reader: &mut Reader<'_>, order: ByteOrder, kind: Kind) -> Result<Self> {
        match kind {
            Kind::Integer => Ok(Self::Integer(reader.u32(order)? as i32)),
            Kind::Text => {
                let len = reader.u32(order)? as usize;
                Ok(Self::Text(reader.text(len)?))
            }
        }
    }

    fn kind(&self) -> Kind {
        match self {
            Self::Integer(_) => Kind::Integer,
            Self::Text(_) => Kind::Text,
        }
    }
}

impl From<&str> for Value {
    fn from(text: &str) -> Self {
        Self::Text(text.to_string())
    }
}

#[derive(Debug)]
pub(crate) struct XSettings {
    order: ByteOrder,
    serial: u32,
    entries: Vec<Entry>,
}

impl XSettings {
    pub(crate) fn empty() -> Self {
        Self {
            order: ByteOrder::Little,
            serial: 1,
            entries: Vec::new(),
        }
    }

    /// Fails if the blob is malformed or holds a kind this type can't write
    /// back.
    pub(crate) fn parse(blob: &[u8]) -> Result<Self> {
        let mut reader = Reader::new(blob);
        let order = ByteOrder::from_flag(reader.u8()?);
        reader.skip(3)?; // unused
        let serial = reader.u32(order)?;
        let count = reader.u32(order)?;

        let entries = (0..count)
            .map(|_| Entry::read(&mut reader, order))
            .collect::<Result<Vec<_>>>()?;

        Ok(Self {
            order,
            serial,
            entries,
        })
    }

    pub(crate) fn blob(&self) -> Vec<u8> {
        let mut out = Vec::new();
        out.push(self.order.flag());
        out.extend_from_slice(&[0; 3]); // unused
        out.extend_from_slice(&self.order.encode_u32(self.serial));
        out.extend_from_slice(&self.order.encode_u32(self.entries.len() as u32));

        for entry in &self.entries {
            entry.write(&mut out, self.order, self.serial);
        }
        out
    }

    pub(crate) fn len(&self) -> usize {
        self.entries.len()
    }

    /// Replace `name` where it stands, or append it if it is new.
    pub(crate) fn set(&mut self, name: &str, value: impl Into<Value>) {
        let value = value.into();
        match self.entries.iter_mut().find(|entry| entry.name == name) {
            Some(entry) => entry.value = value,
            None => self.entries.push(Entry {
                name: name.to_string(),
                value,
            }),
        }
    }

    /// Advance the serial, skipping 0 on wraparound.
    pub(crate) fn bump(&mut self) -> u32 {
        self.serial = self.serial.wrapping_add(1).max(1);
        self.serial
    }
}
