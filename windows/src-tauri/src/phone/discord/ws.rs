// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Discord's Gateway over a real WebSocket (#497). wss:// goes through the
//! system's own TLS on Windows (schannel, through native-tls, as reqwest
//! does) and through rustls with the system's certificates on Linux, so
//! no OpenSSL comes along. Plain ws:// only for a development build's
//! stand-in Gateway.

use std::io::{Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::time::{Duration, Instant};

use tungstenite::protocol::CloseFrame;
use tungstenite::protocol::frame::coding::CloseCode;
use tungstenite::{HandshakeError, Message, WebSocket};

use super::gateway::{Dial, Frame, Socket};

/// How long connecting, the TLS handshake and the upgrade may take.
const CONNECT: Duration = Duration::from_secs(10);

trait Stream: Read + Write + Send {}
impl<T: Read + Write + Send> Stream for T {}

pub struct Live;

struct Ws {
    socket: WebSocket<Box<dyn Stream>>,
    /// The same connection, for each read's timeout.
    tcp: TcpStream,
}

fn waiting(error: &std::io::Error) -> bool {
    matches!(
        error.kind(),
        std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut
    )
}

impl Socket for Ws {
    fn send(&mut self, text: &str) -> bool {
        self.socket.send(Message::text(text)).is_ok()
    }

    fn recv(&mut self, wait: Duration) -> Frame {
        let _ = self
            .tcp
            .set_read_timeout(Some(wait.max(Duration::from_millis(10))));
        match self.socket.read() {
            Ok(Message::Text(text)) => Frame::Text(text.as_str().to_owned()),
            Ok(Message::Close(frame)) => Frame::Closed(frame.map(|f| u16::from(f.code))),
            // A ping's pong goes with the next write; flushed now.
            Ok(_) => {
                let _ = self.socket.flush();
                Frame::Nothing
            }
            Err(tungstenite::Error::Io(error)) if waiting(&error) => Frame::Nothing,
            Err(_) => Frame::Closed(None),
        }
    }

    fn close(&mut self, code: u16) {
        let _ = self.socket.close(Some(CloseFrame {
            code: CloseCode::from(code),
            reason: "".into(),
        }));
        let _ = self.socket.flush();
    }
}

#[cfg(windows)]
fn secure(host: &str, tcp: TcpStream) -> Option<Box<dyn Stream>> {
    let connector = native_tls::TlsConnector::new().ok()?;
    let deadline = Instant::now() + CONNECT;
    let mut attempt = connector.connect(host, tcp);
    loop {
        match attempt {
            Ok(stream) => return Some(Box::new(stream)),
            Err(native_tls::HandshakeError::WouldBlock(mid)) if Instant::now() < deadline => {
                attempt = mid.handshake();
            }
            Err(_) => return None,
        }
    }
}

#[cfg(target_os = "linux")]
fn secure(host: &str, tcp: TcpStream) -> Option<Box<dyn Stream>> {
    use std::sync::{Arc, OnceLock};
    static CONFIG: OnceLock<Option<Arc<rustls::ClientConfig>>> = OnceLock::new();
    let config = CONFIG
        .get_or_init(|| {
            let mut roots = rustls::RootCertStore::empty();
            for certificate in rustls_native_certs::load_native_certs().certs {
                let _ = roots.add(certificate);
            }
            if roots.is_empty() {
                eprintln!("openbar: no system certificates for Discord's Gateway");
                return None;
            }
            // ring, which cross-builds without cmake; post-quantum key
            // exchange (what the deprecation is about) isn't needed here.
            #[allow(deprecated)]
            let provider = Arc::new(rustls::crypto::ring::default_provider());
            let config = rustls::ClientConfig::builder_with_provider(provider)
                .with_safe_default_protocol_versions()
                .ok()?
                .with_root_certificates(roots)
                .with_no_client_auth();
            Some(Arc::new(config))
        })
        .clone()?;
    let name = rustls::pki_types::ServerName::try_from(host.to_owned()).ok()?;
    let connection = rustls::ClientConnection::new(config, name).ok()?;
    Some(Box::new(rustls::StreamOwned::new(connection, tcp)))
}

/// The upgrade, its answer waited on through reads that time out.
fn upgrade(url: &str, stream: Box<dyn Stream>) -> Option<WebSocket<Box<dyn Stream>>> {
    let deadline = Instant::now() + CONNECT;
    let mut attempt = tungstenite::client::client(url, stream);
    loop {
        match attempt {
            Ok((socket, _)) => return Some(socket),
            Err(HandshakeError::Interrupted(mid)) if Instant::now() < deadline => {
                attempt = mid.handshake();
            }
            Err(_) => return None,
        }
    }
}

impl Dial for Live {
    fn dial(&self, url: &str) -> Option<Box<dyn Socket>> {
        let parsed = url::Url::parse(url).ok()?;
        let tls = match parsed.scheme() {
            "wss" => true,
            // A stand-in Gateway on this computer, for tests only.
            "ws" if cfg!(debug_assertions) => false,
            _ => return None,
        };
        let host = parsed.host_str()?.to_owned();
        let port = parsed.port_or_known_default()?;
        let tcp = (host.as_str(), port)
            .to_socket_addrs()
            .ok()?
            .find_map(|address| TcpStream::connect_timeout(&address, CONNECT).ok())?;
        let _ = tcp.set_nodelay(true);
        tcp.set_read_timeout(Some(CONNECT)).ok()?;
        tcp.set_write_timeout(Some(CONNECT)).ok()?;
        let handle = tcp.try_clone().ok()?;
        let stream: Box<dyn Stream> = if tls {
            secure(host.trim_start_matches('[').trim_end_matches(']'), tcp)?
        } else {
            Box::new(tcp)
        };
        let socket = upgrade(url, stream)?;
        Some(Box::new(Ws {
            socket,
            tcp: handle,
        }))
    }
}

#[cfg(all(test, target_os = "linux"))]
mod tests {
    use super::*;
    use std::net::TcpListener;

    #[test]
    fn a_stand_in_gateway_is_spoken_to_over_plain_ws() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        let server = std::thread::spawn(move || {
            let (stream, _) = listener.accept().unwrap();
            let mut ws = tungstenite::accept(stream).unwrap();
            ws.send(Message::text(
                r#"{"op":10,"d":{"heartbeat_interval":45000}}"#,
            ))
            .unwrap();
            let said = loop {
                if let Message::Text(text) = ws.read().unwrap() {
                    break text.as_str().to_owned();
                }
            };
            ws.close(Some(CloseFrame {
                code: CloseCode::from(4014),
                reason: "".into(),
            }))
            .unwrap();
            let _ = ws.flush();
            said
        });
        let mut socket = Live
            .dial(&format!("ws://127.0.0.1:{port}/?v=10&encoding=json"))
            .unwrap();
        let hello = loop {
            match socket.recv(Duration::from_millis(200)) {
                Frame::Text(text) => break text,
                Frame::Nothing => continue,
                Frame::Closed(code) => panic!("closed {code:?}"),
            }
        };
        assert!(hello.contains("heartbeat_interval"));
        assert!(socket.send(r#"{"op":2}"#));
        let closed = loop {
            match socket.recv(Duration::from_millis(200)) {
                Frame::Closed(code) => break code,
                _ => continue,
            }
        };
        assert_eq!(closed, Some(4014));
        assert_eq!(server.join().unwrap(), r#"{"op":2}"#);
        // Only wss:// and ws:// are dialed.
        assert!(Live.dial("http://127.0.0.1:1/").is_none());
    }
}
