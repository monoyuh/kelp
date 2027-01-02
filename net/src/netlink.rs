//! Minimal raw Linux netlink route socket (`AF_NETLINK`/`RTMGRP_LINK`).
//!
//! No `libc` crate: only the handful of libc symbols needed for a read-only
//! link-event socket are declared directly.

use std::fs::File;
use std::io;
use std::mem::size_of;
use std::os::fd::{AsRawFd, FromRawFd, RawFd};
use std::os::raw::{c_int, c_short, c_void};
use std::time::Duration;

pub const AF_NETLINK: c_int = 16;
const SOCK_DGRAM: c_int = 2;
const NETLINK_ROUTE: c_int = 0;
const RTMGRP_LINK: u32 = 1;

const F_SETFD: c_int = 2;
const FD_CLOEXEC: c_int = 1;
const MSG_DONTWAIT: c_int = 0x40;

const EINTR: i32 = 4;
const EAGAIN: i32 = 11;

pub const NLMSG_NOOP: u16 = 1;
pub const NLMSG_ERROR: u16 = 2;
pub const NLMSG_DONE: u16 = 3;
pub const RTM_NEWLINK: u16 = 16;
pub const RTM_DELLINK: u16 = 17;
const IFLA_IFNAME: u16 = 3;

pub const POLLIN: c_short = 0x001;
pub const POLLERR: c_short = 0x008;
pub const POLLHUP: c_short = 0x010;
pub const POLLNVAL: c_short = 0x020;

#[repr(C)]
struct SockAddrNl {
    nl_family: u16,
    nl_pad: u16,
    nl_pid: u32,
    nl_groups: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct PollFd {
    pub fd: c_int,
    pub events: c_short,
    pub revents: c_short,
}

extern "C" {
    fn socket(domain: c_int, ty: c_int, protocol: c_int) -> c_int;
    fn bind(fd: c_int, addr: *const SockAddrNl, len: u32) -> c_int;
    fn recv(fd: c_int, buf: *mut c_void, len: usize, flags: c_int) -> isize;
    fn fcntl(fd: c_int, cmd: c_int, ...) -> c_int;
    fn poll(fds: *mut PollFd, nfds: u64, timeout: c_int) -> c_int;
}

/// A netlink route socket subscribed to link add/remove/up/down events.
pub struct NetlinkSocket {
    file: File,
}

impl NetlinkSocket {
    /// Open a read-only `NETLINK_ROUTE` socket joined to `RTMGRP_LINK`.
    pub fn open() -> io::Result<Self> {
        let fd = unsafe { socket(AF_NETLINK, SOCK_DGRAM, NETLINK_ROUTE) };
        if fd < 0 {
            return Err(io::Error::last_os_error());
        }
        // Own the fd immediately so every error path closes it.
        let file = unsafe { File::from_raw_fd(fd) };
        unsafe {
            // Best effort: prevent children (udhcpc, wpa_supplicant) from
            // inheriting the netlink socket.
            let _ = fcntl(fd, F_SETFD, FD_CLOEXEC);
        }
        let addr = SockAddrNl {
            nl_family: AF_NETLINK as u16,
            nl_pad: 0,
            nl_pid: 0,
            nl_groups: RTMGRP_LINK,
        };
        let rc = unsafe {
            bind(
                fd,
                &addr as *const SockAddrNl,
                size_of::<SockAddrNl>() as u32,
            )
        };
        if rc != 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(Self { file })
    }

    pub fn raw_fd(&self) -> RawFd {
        self.file.as_raw_fd()
    }

    /// Non-blocking drain of all queued link events.
    pub fn drain_events(&self) -> io::Result<Vec<LinkEvent>> {
        let mut events = Vec::new();
        let mut buf = [0u8; 32768];
        loop {
            let n = unsafe {
                recv(
                    self.raw_fd(),
                    buf.as_mut_ptr() as *mut c_void,
                    buf.len(),
                    MSG_DONTWAIT,
                )
            };
            if n > 0 {
                events.extend(parse_link_events(&buf[..n as usize]));
                continue;
            }
            if n == 0 {
                break;
            }
            let err = io::Error::last_os_error();
            match err.raw_os_error() {
                Some(EINTR) => continue,
                Some(EAGAIN) => break,
                _ => return Err(err),
            }
        }
        Ok(events)
    }
}

impl AsRawFd for NetlinkSocket {
    fn as_raw_fd(&self) -> RawFd {
        self.file.as_raw_fd()
    }
}

/// Wait for readiness on a set of file descriptors.
/// Returns `Ok(0)` on timeout, `Err(Interrupted)` if a signal interrupted it.
pub fn poll_fds(fds: &mut [PollFd], timeout: Option<Duration>) -> io::Result<usize> {
    let timeout_ms = match timeout {
        Some(d) => d.as_millis().min(c_int::MAX as u128) as c_int,
        None => -1,
    };
    let ready = unsafe { poll(fds.as_mut_ptr(), fds.len() as u64, timeout_ms) };
    if ready < 0 {
        let err = io::Error::last_os_error();
        if err.raw_os_error() == Some(EINTR) {
            return Err(io::Error::from(io::ErrorKind::Interrupted));
        }
        return Err(err);
    }
    Ok(ready as usize)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LinkEventKind {
    New,
    Del,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LinkEvent {
    pub kind: LinkEventKind,
    pub ifindex: i32,
    pub flags: u32,
    pub ifname: Option<String>,
}

fn read_ne_u16(bytes: &[u8]) -> u16 {
    u16::from_ne_bytes([bytes[0], bytes[1]])
}

fn read_ne_u32(bytes: &[u8]) -> u32 {
    u32::from_ne_bytes([bytes[0], bytes[1], bytes[2], bytes[3]])
}

fn read_ne_i32(bytes: &[u8]) -> i32 {
    i32::from_ne_bytes([bytes[0], bytes[1], bytes[2], bytes[3]])
}

/// Parse the `RTM_NEWLINK` / `RTM_DELLINK` messages in one netlink datagram.
pub fn parse_link_events(data: &[u8]) -> Vec<LinkEvent> {
    let mut events = Vec::new();
    let mut offset = 0usize;
    while offset + 16 <= data.len() {
        let msg_len = read_ne_u32(&data[offset..offset + 4]) as usize;
        let msg_type = read_ne_u16(&data[offset + 4..offset + 6]);
        // NLMSG_HDRLEN is 16 and every header starts 4-byte aligned.
        if msg_len < 16 || offset + msg_len > data.len() {
            break;
        }
        let msg = &data[offset..offset + msg_len];
        let kind = match msg_type {
            RTM_NEWLINK => Some(LinkEventKind::New),
            RTM_DELLINK => Some(LinkEventKind::Del),
            _ => None,
        };
        if let Some(kind) = kind {
            // struct ifinfomsg follows the 16-byte nlmsghdr and is 16 bytes.
            if msg.len() >= 32 {
                let ifindex = read_ne_i32(&msg[20..24]);
                let flags = read_ne_u32(&msg[24..28]);
                let mut ifname = None;
                let mut attr = 32usize;
                while attr + 4 <= msg.len() {
                    let rta_len = read_ne_u16(&msg[attr..attr + 2]) as usize;
                    let rta_type = read_ne_u16(&msg[attr + 2..attr + 4]) & 0x3fff;
                    if rta_len < 4 || attr + rta_len > msg.len() {
                        break;
                    }
                    if rta_type == IFLA_IFNAME {
                        let value = &msg[attr + 4..attr + rta_len];
                        let value = match value.iter().position(|&b| b == 0) {
                            Some(end) => &value[..end],
                            None => value,
                        };
                        ifname = Some(String::from_utf8_lossy(value).into_owned());
                    }
                    let aligned = (rta_len + 3) & !3;
                    if aligned == 0 {
                        break;
                    }
                    attr += aligned;
                }
                events.push(LinkEvent {
                    kind,
                    ifindex,
                    flags,
                    ifname,
                });
            }
        }
        let aligned = (msg_len + 3) & !3;
        if aligned == 0 {
            break;
        }
        offset += aligned;
    }
    events
}

#[cfg(test)]
mod tests {
    use super::*;

    fn push_u16(out: &mut Vec<u8>, value: u16) {
        out.extend_from_slice(&value.to_ne_bytes());
    }

    fn push_u32(out: &mut Vec<u8>, value: u32) {
        out.extend_from_slice(&value.to_ne_bytes());
    }

    fn link_message(msg_type: u16, ifindex: i32, flags: u32, ifname: &str) -> Vec<u8> {
        let name_len = ifname.len() + 1;
        let attr_len = 4 + name_len;
        let aligned_attr = (attr_len + 3) & !3;
        let total = 32 + aligned_attr;
        let mut msg = Vec::with_capacity(total);
        push_u32(&mut msg, total as u32); // nlmsg_len
        push_u16(&mut msg, msg_type); // nlmsg_type
        push_u16(&mut msg, 0); // nlmsg_flags
        push_u32(&mut msg, 1); // nlmsg_seq
        push_u32(&mut msg, 0); // nlmsg_pid
        msg.push(0); // ifi_family
        msg.push(0); // padding
        push_u16(&mut msg, 1); // ifi_type (ARPHRD_ETHER)
        push_u32(&mut msg, ifindex as u32); // ifi_index
        push_u32(&mut msg, flags); // ifi_flags
        push_u32(&mut msg, 0); // ifi_change
        push_u16(&mut msg, attr_len as u16); // rta_len
        push_u16(&mut msg, IFLA_IFNAME); // rta_type
        msg.extend_from_slice(ifname.as_bytes());
        msg.push(0);
        while msg.len() < total {
            msg.push(0);
        }
        assert_eq!(msg.len(), total);
        msg
    }

    #[test]
    fn parses_new_and_del_link_messages() {
        let mut data = link_message(RTM_NEWLINK, 2, 0x1003, "eth0");
        let del = link_message(RTM_DELLINK, 3, 0, "usb0");
        data.extend_from_slice(&del);
        // `del` is already 4-byte aligned (name lengths chosen above).
        let events = parse_link_events(&data);
        assert_eq!(
            events,
            vec![
                LinkEvent {
                    kind: LinkEventKind::New,
                    ifindex: 2,
                    flags: 0x1003,
                    ifname: Some("eth0".into())
                },
                LinkEvent {
                    kind: LinkEventKind::Del,
                    ifindex: 3,
                    flags: 0,
                    ifname: Some("usb0".into())
                }
            ]
        );
    }

    #[test]
    fn ignores_non_link_and_truncated_messages() {
        let mut data = link_message(RTM_NEWLINK, 2, 0x1, "wl");
        let msg_len = read_ne_u32(&data[..4]) as usize;
        data[4..6].copy_from_slice(&NLMSG_NOOP.to_ne_bytes());
        assert!(parse_link_events(&data[..msg_len]).is_empty());
        // NLMSG_ERROR is ignored too.
        data[4..6].copy_from_slice(&NLMSG_ERROR.to_ne_bytes());
        assert!(parse_link_events(&data[..msg_len]).is_empty());
        // A truncated leading length is rejected without panicking.
        assert!(parse_link_events(&[1, 2, 3]).is_empty());
        let mut bogus = vec![0u8; 16];
        bogus[0] = 0xff;
        bogus[1] = 0xff;
        bogus[2] = 0xff;
        bogus[3] = 0xff;
        assert!(parse_link_events(&bogus).is_empty());
    }
}
