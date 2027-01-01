//! Only the unprivileged child handles HTTP. No command, path, or arguments cross to the parent.
use std::io::{self, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::time::{Duration, Instant};

const ORIGIN: &[u8] = b"http://127.0.0.1:29941";
const HOST: &str = "127.0.0.1:49530";
const START: &[u8] = br#"{"action":"start"}"#;

#[derive(Debug, PartialEq)]
enum Route { Status, Options, Start, Deny, More }
use Route::*;

fn parse(buf: &[u8]) -> Route {
    let mut headers = [httparse::EMPTY_HEADER; 48];
    let mut req = httparse::Request::new(&mut headers);
    let n = match req.parse(buf) {
        Ok(httparse::Status::Complete(n)) => n,
        Ok(httparse::Status::Partial) => return More,
        Err(_) => return Deny,
    };
    let mut host = None;
    let mut origin = None;
    let mut len = None;
    let mut ct = None;
    let mut preflight = None;
    for h in req.headers.iter() {
        let field = if h.name.eq_ignore_ascii_case("host") { &mut host }
            else if h.name.eq_ignore_ascii_case("origin") { &mut origin }
            else if h.name.eq_ignore_ascii_case("content-length") { &mut len }
            else if h.name.eq_ignore_ascii_case("content-type") { &mut ct }
            else if h.name.eq_ignore_ascii_case("access-control-request-method") { &mut preflight }
            else if h.name.eq_ignore_ascii_case("transfer-encoding") { return Deny }
            else { continue };
        if field.replace(h.value).is_some() {return Deny}
    }
    if host != Some(HOST.as_bytes()) || (origin.is_some() && origin != Some(ORIGIN)) {
        return Deny;
    }
    match (req.method, req.path) {
        (Some("GET"), Some("/api/status")) if buf.len()==n => Status,
        (Some("OPTIONS"), Some("/api/control")) if origin==Some(ORIGIN) && preflight==Some(b"POST") => Options,
        (Some("OPTIONS"), Some("/api/status")) if origin==Some(ORIGIN) && preflight==Some(b"GET") => Options,
        (Some("POST"), Some("/api/control")) if origin==Some(ORIGIN) &&
            len==Some(START.len().to_string().as_bytes()) &&
            ct.is_some_and(|s| s.eq_ignore_ascii_case(b"application/json")) => {
            if buf.len()-n < START.len() { More }
            else if &buf[n..] == START { Start } else { Deny }
        }
        _ => Deny,
    }
}

fn handle(mut s: TcpStream, status: &str) -> io::Result<bool> {
    let mut buf=[0;8192];
    let mut n=0;
    let end=Instant::now()+Duration::from_millis(1300);
    let route=loop {
        let left=end.saturating_duration_since(Instant::now());
        if left.is_zero() || n==buf.len() {break Deny}
        s.set_read_timeout(Some(left))?;
        let size=s.read(&mut buf[n..])?;
        if size==0 {return Ok(false)}
        n+=size;
        let r=parse(&buf[..n]);
        if r!=More {break r}
    };
    let (code,body)=match route {
        Status => ("200 OK",status),
        Options => ("204 No Content",""),
        Start => ("202 Accepted",r#"{"ok":true,"phase":"STARTING"}"#),
        _ => ("403 Forbidden",r#"{"ok":false}"#),
    };
    s.set_write_timeout(Some(Duration::from_millis(500)))?;
    let length=if route==Options {String::new()}else{format!("Content-Length: {}\r\n",body.len())};
    let cors=if route==Deny {""}else{
        "Access-Control-Allow-Origin: http://127.0.0.1:29941\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type\r\n"
    };
    let res=write!(s,"HTTP/1.1 {code}\r\n{cors}Cache-Control: no-store\r\nContent-Type: application/json\r\n{length}Connection: close\r\n\r\n{body}");
    // An accepted click still counts if Chromium closes the socket during hand-off.
    if route!=Start {res?}
    Ok(route==Start)
}

pub fn wait(last: &str) -> io::Result<()> {
    let socket=TcpListener::bind(HOST)?;
    let status=format!(r#"{{"ok":true,"phase":"STANDBY","launcher":"8.5","last":"{last}"}}"#);
    eprintln!("CarPlay standby ready ({last})");
    for client in socket.incoming() {
        if handle(client?, &status).unwrap_or(false) {return Ok(())}
    }
    Err(io::ErrorKind::UnexpectedEof.into())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn post(origin:&str, body:&str) -> String {
        format!("POST /api/control HTTP/1.1\r\nHost: {HOST}\r\nOrigin: {origin}\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{body}",body.len())
    }
    #[test]
    fn strict_click() {
        let ok=post("http://127.0.0.1:29941",r#"{"action":"start"}"#);
        for n in 0..ok.len(){assert_eq!(parse(&ok.as_bytes()[..n]),More)}
        assert_eq!(parse(ok.as_bytes()),Start);
        for bad in [ok.replace("start","other"),ok.replace("29941","29942"),ok.replace("49530","49531"),
            ok.replace("Origin:","X-Other:"),ok.replace("application/json","text/plain"),
            ok.replace("Host:","Origin: null\r\nHost:"),ok.replace("Host:","Transfer-Encoding: chunked\r\nHost:"),
            ok.replace("/api/control","/api/status"),ok+"x"] {
            assert_eq!(parse(bad.as_bytes()),Deny);
        }
    }
    #[test]
    fn read_only() {
        assert_eq!(parse(format!("GET /api/status HTTP/1.1\r\nHost: {HOST}\r\n\r\n").as_bytes()),Status);
        assert_eq!(parse(format!("OPTIONS /api/control HTTP/1.1\r\nHost: {HOST}\r\nOrigin: http://127.0.0.1:29941\r\nAccess-Control-Request-Method: POST\r\n\r\n").as_bytes()),Options);
        assert_eq!(parse(format!("GET /api/control HTTP/1.1\r\nHost: {HOST}\r\n\r\n").as_bytes()),Deny);
    }
}
