//! Minimal GPT partition table writer for peregrine-install.
//!
//! Creates a 128-entry GPT with protective MBR, primary header at LBA 1 and
//! backup entries/header at the end of the disk. Layout is fixed:
//!   1. EFI System Partition (FAT32)
//!   2. BIOS boot partition (raw, for Limine's BIOS stages)
//!   3. Peregrine root (ext2/ext4 driver)

use std::fs::File;
use std::io::{Read, Write};

pub const SECTOR: u64 = 512;
const ENTRY_COUNT: u32 = 128;
const ENTRY_SIZE: u32 = 128;
const ENTRY_SECTORS: u64 = (ENTRY_COUNT as u64 * ENTRY_SIZE as u64) / SECTOR; // 32
const FIRST_USABLE: u64 = 2048;
const BIOS_BOOT_SECTORS: u64 = 2048; // 1 MiB

pub const ESP_TYPE: &str = "c12a7328-f81f-11d2-ba4b-00a0c93ec93b";
pub const BIOS_BOOT_TYPE: &str = "21686148-6449-6e6f-744e-656564454649";
pub const LINUX_FS_TYPE: &str = "0fc63daf-8483-4772-8e79-3d69d8477de4";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Guid(pub [u8; 16]);

impl Guid {
    /// Parse a canonical GUID/UUID string into its on-disk (mixed-endian)
    /// 16-byte representation.
    pub fn parse(s: &str) -> Result<Guid, String> {
        let hex: String = s.chars().filter(|c| *c != '-').collect();
        if hex.len() != 32 {
            return Err(format!("invalid GUID '{s}'"));
        }
        let mut canon = [0u8; 16];
        for (i, slot) in canon.iter_mut().enumerate() {
            *slot = u8::from_str_radix(&hex[i * 2..i * 2 + 2], 16)
                .map_err(|_| format!("invalid GUID '{s}'"))?;
        }
        Ok(Guid(canonical_to_disk(&canon)))
    }

    pub fn random(rng: &mut File) -> Result<Guid, String> {
        let mut canonical = [0u8; 16];
        rng.read_exact(&mut canonical)
            .map_err(|e| format!("cannot read /dev/urandom: {e}"))?;
        // RFC 4122 version 4, variant 1.
        canonical[6] = (canonical[6] & 0x0f) | 0x40;
        canonical[8] = (canonical[8] & 0x3f) | 0x80;
        Ok(Guid(canonical_to_disk(&canonical)))
    }

    /// Canonical lowercase `xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx` form, as
    /// used by Linux's `PARTUUID=` and `root=PARTUUID=...`.
    pub fn to_canonical(&self) -> String {
        let c = disk_to_canonical(&self.0);
        format!(
            "{:02x}{:02x}{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}-{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}",
            c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7],
            c[8], c[9], c[10], c[11], c[12], c[13], c[14], c[15]
        )
    }
}

fn canonical_to_disk(c: &[u8; 16]) -> [u8; 16] {
    [
        c[3], c[2], c[1], c[0], c[5], c[4], c[7], c[6], c[8], c[9], c[10], c[11], c[12], c[13],
        c[14], c[15],
    ]
}

fn disk_to_canonical(d: &[u8; 16]) -> [u8; 16] {
    [
        d[3], d[2], d[1], d[0], d[5], d[4], d[7], d[6], d[8], d[9], d[10], d[11], d[12], d[13],
        d[14], d[15],
    ]
}

#[derive(Debug, Clone)]
pub struct Partition {
    pub type_guid: Guid,
    pub unique_guid: Guid,
    pub first_lba: u64,
    pub last_lba: u64,
    pub name: String,
}

impl Partition {
    pub fn sectors(&self) -> u64 {
        self.last_lba - self.first_lba + 1
    }

    pub fn bytes(&self) -> u64 {
        self.sectors() * SECTOR
    }
}

#[derive(Debug, Clone)]
pub struct Layout {
    pub total_sectors: u64,
    pub disk_guid: Guid,
    pub esp: Partition,
    pub bios_boot: Partition,
    pub root: Partition,
}

impl Layout {
    pub fn plan(total_sectors: u64, efi_mib: u64, rng: &mut File) -> Result<Layout, String> {
        if total_sectors * SECTOR < 2 * 1024 * 1024 * 1024 {
            return Err(format!(
                "disk is too small ({} MiB); at least 2 GiB is required",
                total_sectors * SECTOR / (1024 * 1024)
            ));
        }
        if !(64..=4096).contains(&efi_mib) {
            return Err("--efi-size must be between 64 and 4096 MiB".into());
        }
        let efi_sectors = efi_mib * 2048;
        let last_usable = total_sectors - 1 - ENTRY_SECTORS - 1;
        let esp_first = FIRST_USABLE;
        let esp_last = esp_first + efi_sectors - 1;
        let bios_first = esp_last + 1;
        let bios_last = bios_first + BIOS_BOOT_SECTORS - 1;
        let root_first = bios_last + 1;
        if root_first >= last_usable || (last_usable - root_first + 1) * SECTOR < 512 * 1024 * 1024
        {
            return Err(format!(
                "disk is too small for a {} MiB EFI partition plus a 512 MiB root partition",
                efi_mib
            ));
        }
        Ok(Layout {
            total_sectors,
            disk_guid: Guid::random(rng)?,
            esp: Partition {
                type_guid: Guid::parse(ESP_TYPE)?,
                unique_guid: Guid::random(rng)?,
                first_lba: esp_first,
                last_lba: esp_last,
                name: "EFI System".into(),
            },
            bios_boot: Partition {
                type_guid: Guid::parse(BIOS_BOOT_TYPE)?,
                unique_guid: Guid::random(rng)?,
                first_lba: bios_first,
                last_lba: bios_last,
                name: "BIOS boot".into(),
            },
            root: Partition {
                type_guid: Guid::parse(LINUX_FS_TYPE)?,
                unique_guid: Guid::random(rng)?,
                first_lba: root_first,
                last_lba: last_usable,
                name: "Peregrine root".into(),
            },
        })
    }

    /// Serialize the GPT as `(head, tail)` where `head` is the first 34
    /// sectors (protective MBR + primary header + entries) and `tail` is the
    /// last 33 sectors (backup entries + backup header).
    pub fn encode(&self) -> (Vec<u8>, Vec<u8>) {
        let mut entries = vec![0u8; (ENTRY_COUNT as usize) * (ENTRY_SIZE as usize)];
        for (i, part) in [&self.esp, &self.bios_boot, &self.root].iter().enumerate() {
            let off = i * ENTRY_SIZE as usize;
            let e = &mut entries[off..off + ENTRY_SIZE as usize];
            e[0..16].copy_from_slice(&part.type_guid.0);
            e[16..32].copy_from_slice(&part.unique_guid.0);
            e[32..40].copy_from_slice(&part.first_lba.to_le_bytes());
            e[40..48].copy_from_slice(&part.last_lba.to_le_bytes());
            e[48..56].copy_from_slice(&0u64.to_le_bytes()); // attributes
            for (j, unit) in part.name.encode_utf16().take(35).enumerate() {
                e[56 + j * 2..58 + j * 2].copy_from_slice(&unit.to_le_bytes());
            }
        }
        let entries_crc = crc32(&entries);
        let backup_lba = self.total_sectors - 1;
        let backup_entries_lba = self.total_sectors - 1 - ENTRY_SECTORS;

        let mut head = vec![0u8; (1 + 1 + ENTRY_SECTORS as usize) * SECTOR as usize];
        write_protective_mbr(&mut head[0..512], self.total_sectors);
        let header = build_header(
            self.disk_guid,
            1,
            backup_lba,
            self.last_usable(),
            2,
            entries_crc,
        );
        head[512..512 + 92].copy_from_slice(&header);
        head[1024..1024 + entries.len()].copy_from_slice(&entries);

        let mut tail = vec![0u8; ENTRY_SECTORS as usize * SECTOR as usize + 512];
        tail[0..entries.len()].copy_from_slice(&entries);
        let backup = build_header(
            self.disk_guid,
            backup_lba,
            1,
            self.last_usable(),
            backup_entries_lba,
            entries_crc,
        );
        tail[entries.len()..entries.len() + 92].copy_from_slice(&backup);
        (head, tail)
    }

    fn last_usable(&self) -> u64 {
        self.total_sectors - 1 - ENTRY_SECTORS - 1
    }

    pub fn write(&self, disk: &mut File) -> Result<(), String> {
        let (head, tail) = self.encode();
        std::io::Seek::seek(disk, std::io::SeekFrom::Start(0))
            .map_err(|e| format!("seek failed: {e}"))?;
        disk.write_all(&head)
            .map_err(|e| format!("cannot write primary GPT: {e}"))?;
        let tail_off = (self.total_sectors - (tail.len() as u64 / SECTOR)) * SECTOR;
        std::io::Seek::seek(disk, std::io::SeekFrom::Start(tail_off))
            .map_err(|e| format!("seek failed: {e}"))?;
        disk.write_all(&tail)
            .map_err(|e| format!("cannot write backup GPT: {e}"))?;
        disk.sync_all()
            .map_err(|e| format!("cannot flush partition table: {e}"))
    }
}

fn write_protective_mbr(sector: &mut [u8], total_sectors: u64) {
    let size = (total_sectors.saturating_sub(1)).min(u32::MAX as u64) as u32;
    let e = &mut sector[446..462];
    e[0] = 0x00; // not bootable (Limine writes its own MBR boot code later)
    e[1..4].copy_from_slice(&[0x00, 0x02, 0x00]);
    e[4] = 0xee; // GPT protective
    e[5..8].copy_from_slice(&[0xff, 0xff, 0xff]);
    e[8..12].copy_from_slice(&1u32.to_le_bytes());
    e[12..16].copy_from_slice(&size.to_le_bytes());
    sector[510] = 0x55;
    sector[511] = 0xaa;
}

fn build_header(
    disk_guid: Guid,
    current_lba: u64,
    backup_lba: u64,
    last_usable: u64,
    entries_lba: u64,
    entries_crc: u32,
) -> [u8; 92] {
    let mut h = [0u8; 92];
    h[0..8].copy_from_slice(b"EFI PART");
    h[8..12].copy_from_slice(&0x0001_0000u32.to_le_bytes());
    h[12..16].copy_from_slice(&92u32.to_le_bytes());
    // h[16..20] is the header CRC, filled in below.
    h[24..32].copy_from_slice(&current_lba.to_le_bytes());
    h[32..40].copy_from_slice(&backup_lba.to_le_bytes());
    h[40..48].copy_from_slice(&FIRST_USABLE.to_le_bytes());
    h[48..56].copy_from_slice(&last_usable.to_le_bytes());
    h[56..72].copy_from_slice(&disk_guid.0);
    h[72..80].copy_from_slice(&entries_lba.to_le_bytes());
    h[80..84].copy_from_slice(&ENTRY_COUNT.to_le_bytes());
    h[84..88].copy_from_slice(&ENTRY_SIZE.to_le_bytes());
    h[88..92].copy_from_slice(&entries_crc.to_le_bytes());
    let crc = crc32(&h);
    h[16..20].copy_from_slice(&crc.to_le_bytes());
    h
}

pub fn crc32(data: &[u8]) -> u32 {
    let mut crc = 0xffff_ffffu32;
    for &byte in data {
        crc ^= byte as u32;
        for _ in 0..8 {
            crc = if crc & 1 != 0 {
                (crc >> 1) ^ 0xedb8_8320
            } else {
                crc >> 1
            };
        }
    }
    !crc
}

#[cfg(test)]
mod tests {
    use super::*;

    fn layout() -> Layout {
        let mut urandom = File::open("/dev/urandom").unwrap();
        Layout::plan(100 * 1024 * 1024, 512, &mut urandom).unwrap()
    }

    #[test]
    fn guid_round_trips_and_uses_disk_endianness() {
        let g = Guid::parse(BIOS_BOOT_TYPE).unwrap();
        // "Hah!IdontNeedEFI" is the byte sequence Limine looks for.
        assert_eq!(&g.0, b"Hah!IdontNeedEFI");
        let esp = Guid::parse(ESP_TYPE).unwrap();
        assert_eq!(esp.to_canonical(), ESP_TYPE);
    }

    #[test]
    fn crc32_matches_known_vector() {
        assert_eq!(crc32(b"123456789"), 0xcbf4_3926);
    }

    #[test]
    fn plan_places_three_aligned_partitions() {
        let l = layout();
        assert_eq!(l.esp.first_lba, 2048);
        assert_eq!(l.esp.sectors(), 512 * 2048);
        assert_eq!(l.bios_boot.first_lba, l.esp.last_lba + 1);
        assert_eq!(l.bios_boot.sectors(), 2048);
        assert_eq!(l.root.first_lba, l.bios_boot.last_lba + 1);
        assert_eq!(l.root.last_lba, l.total_sectors - 34);
    }

    #[test]
    fn rejects_tiny_disks_and_huge_efi_partitions() {
        let mut urandom = File::open("/dev/urandom").unwrap();
        assert!(Layout::plan(1024, 512, &mut urandom).is_err());
        assert!(Layout::plan(100 * 1024 * 1024, 5000, &mut urandom).is_err());
    }

    #[test]
    fn encoded_gpt_has_valid_headers_and_mbr() {
        let l = layout();
        let (head, tail) = l.encode();
        assert_eq!(head.len(), 34 * 512);
        assert_eq!(tail.len(), 33 * 512);
        assert_eq!(&head[510..512], &[0x55, 0xaa]);
        assert_eq!(head[446 + 4], 0xee);
        let h = &head[512..604];
        assert_eq!(&h[0..8], b"EFI PART");
        let stored = u32::from_le_bytes(h[16..20].try_into().unwrap());
        let mut zeroed = h.to_vec();
        zeroed[16..20].fill(0);
        assert_eq!(stored, crc32(&zeroed));
        assert_eq!(u64::from_le_bytes(h[24..32].try_into().unwrap()), 1);
        assert_eq!(
            u64::from_le_bytes(h[32..40].try_into().unwrap()),
            l.total_sectors - 1
        );
        assert_eq!(u64::from_le_bytes(h[72..80].try_into().unwrap()), 2);
        assert_eq!(
            u64::from_le_bytes(h[32..40].try_into().unwrap()),
            l.total_sectors - 1
        );
        // backup header
        let b = &tail[32 * 512..32 * 512 + 92];
        assert_eq!(&b[0..8], b"EFI PART");
        let bstored = u32::from_le_bytes(b[16..20].try_into().unwrap());
        let mut bz = b.to_vec();
        bz[16..20].fill(0);
        assert_eq!(bstored, crc32(&bz));
        assert_eq!(
            u64::from_le_bytes(b[24..32].try_into().unwrap()),
            l.total_sectors - 1
        );
        assert_eq!(u64::from_le_bytes(b[32..40].try_into().unwrap()), 1);
        assert_eq!(
            u64::from_le_bytes(b[72..80].try_into().unwrap()),
            l.total_sectors - 1 - ENTRY_SECTORS
        );
        // entries crc matches header
        let entries_crc = u32::from_le_bytes(h[88..92].try_into().unwrap());
        assert_eq!(entries_crc, crc32(&head[1024..1024 + 128 * 128]));
        assert_eq!(entries_crc, crc32(&tail[0..128 * 128]));
    }
}
