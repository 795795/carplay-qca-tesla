//! On-demand companion for the existing INFOZ receiver. Only --standby speaks HTTP.
//! The parent has one fixed child of each kind. They never listen simultaneously.
mod gate;

#[cfg(target_os="linux")]
mod linux {
    use std::{env,fs,io,path::Path,process::{Child,Command,ExitStatus},sync::atomic::{AtomicBool,Ordering},thread,time::{Duration,Instant}};
    use std::os::unix::fs::MetadataExt;
    const NET: &str="/var/run/netns/chromium";
    const ACTIVE: &str="/opt/games/run/chromium/config.active";
    const PROFILE: &str="/usr/tesla/UI/assets/web-apps/carplay.native";
    const SESSION: &str="/var/car-menu/carplay-v5/run/v3/receiver";
    const CLICK:i32=42;
    const TERM:i32=15;
    static STOP:AtomicBool=AtomicBool::new(false);
    extern "C" fn stop(_:i32) {STOP.store(true,Ordering::Relaxed);}
    fn stopping()->bool {STOP.load(Ordering::Relaxed)}
    extern "C" {
        fn signal(sig:i32, handler:extern "C" fn(i32))->usize;
        fn kill(pid:i32,sig:i32)->i32;
        fn geteuid()->u32;
        fn getppid()->i32;
        fn prctl(op:i32,...)->i32;
    }
    fn ns(path:&str)->Option<(u64,u64)> {
        let meta=fs::metadata(path).ok()?;
        Some((meta.dev(),meta.ino()))
    }
    // Chromium copies its selected WebApp directory here. Never execute the profile.
    fn selected()->bool {
        if !fs::symlink_metadata(ACTIVE).is_ok_and(|m|m.is_file() && m.len()<=256) {return false}
        fs::read_to_string(ACTIVE).is_ok_and(|s|s.trim_end_matches(['\r','\n','/'])==PROFILE)
    }
    fn birth(pid:u32)->Option<u64> {
        let stat=fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
        let (_,tail)=stat.rsplit_once(") ")?;
        if tail.starts_with("Z ") {return None}
        tail.split_whitespace().nth(19)?.parse().ok()
    }
    // A running receiver can outlive a killed manager. Don't compete for its socket.
    fn prior_session(app:&Path) {
        let Ok(record)=fs::read_to_string(SESSION) else {return};
        let Some((id,stamp))=record.split_once(' ') else {return};
        let (Ok(pid),Ok(start))=(id.parse::<u32>(),stamp.parse::<u64>()) else {return};
        if pid<=1 || pid>i32::MAX as u32 || birth(pid)!=Some(start) {return}
        eprintln!("CarPlay: retaining live receiver pid={pid}");
        while birth(pid)==Some(start) {
            if stopping() {
                if fs::read_link(format!("/proc/{pid}/exe")).is_ok_and(|exe|exe==app)
                    && birth(pid)==Some(start) {unsafe {kill(pid as i32,TERM);}}
                break;
            }
            thread::sleep(Duration::from_millis(450));
        }
        if birth(pid)!=Some(start) {let _=fs::remove_file(SESSION);}
    }
    fn finish(child:&mut Child) -> io::Result<()> {
        // A child that exited but hasn't been reaped cannot have its PID reused.
        if child.try_wait()?.is_some(){return Ok(())}
        unsafe {kill(child.id() as i32,TERM);}
        for _ in 0..50 {
            if child.try_wait()?.is_some(){return Ok(())}
            thread::sleep(Duration::from_millis(100));
        }
        let _=child.kill();
        child.wait().map(|_|())
    }
    fn monitor(child:&mut Child, key:(u64,u64), standby:bool)->io::Result<Option<ExitStatus>> {
        let mut invalid=0;
        loop {
            if let Some(status)=child.try_wait()? {return Ok(Some(status))}
            if stopping(){break}
            if standby && !selected() {break}
            if ns(NET)!=Some(key) {
                invalid+=1;
                if invalid>=3 {eprintln!("CarPlay: Chromium network changed");break}
            } else {invalid=0}
            thread::sleep(Duration::from_millis(if standby{220}else{650}));
        }
        finish(child)?;
        Ok(None)
    }
    fn trusted(path:&Path)->bool {
        fs::symlink_metadata(path).is_ok_and(|m|m.is_file() && m.uid()==0 && m.mode() & 0o6022 == 0 && m.mode() & 0o111 != 0)
    }
    fn supervise()->io::Result<()> {
        let this=env::current_exe()?;
        let app=this.with_file_name("carplay-d");
        let host=ns("/proc/self/ns/net").ok_or(io::ErrorKind::NotFound)?;
        if unsafe{signal(TERM,stop)}==usize::MAX || unsafe{signal(2,stop)}==usize::MAX {return Err(io::Error::last_os_error())}
        let mut last="idle";
        prior_session(&app);
        while !stopping() {
            if !selected() {
                last="idle";
                thread::sleep(Duration::from_millis(500));continue;
            }
            let Some(key)=ns(NET).filter(|k|*k!=host) else {
                thread::sleep(Duration::from_millis(700));continue;
            };
            if !trusted(&this) {return Err(io::ErrorKind::PermissionDenied.into())}
            let mut child=Command::new("/usr/bin/nsenter").env_clear()
                .args(["--net=/var/run/netns/chromium","/sbin/chpst","-u","nobody"])
                .arg(&this).args(["--standby",last]).spawn()?;
            let Some(out)=monitor(&mut child,key,true)? else {last="idle";continue};
            if stopping(){break}
            if out.code()!=Some(CLICK) {
                eprintln!("CarPlay standby exited ({out}), retrying");
                thread::sleep(Duration::from_secs(1));continue;
            }
            // Other local WebApps share the same HTTP origin. Recheck at hand-off.
            if !selected() || ns(NET)!=Some(key) || !trusted(&app) {
                last="failed";eprintln!("CarPlay: check receiver ownership or browser network");continue;
            }
            let since=Instant::now();
            // Fixed program and fixed role, no shell and no HTTP data in the environment.
            let mut cmd=Command::new(&app);
            cmd.env_clear().env("PATH","/usr/local/bin:/usr/local/sbin:/bin:/usr/sbin:/usr/bin:/sbin");
            for k in ["CARPLAY_SAP_BACKEND","CARPLAY_DATA_DIR","HOME"] {
                if let Some(v)=env::var_os(k){cmd.env(k,v);}
            }
            let mut child=match cmd.arg("--vehicle").spawn(){
                Ok(c)=>c,
                Err(e)=>{eprintln!("CarPlay receiver launch failed: {e}");last="failed";continue}
            };
            eprintln!("CarPlay: start requested, receiver pid={}",child.id());
            if let Some(start)=birth(child.id()) {
                if let Err(e)=fs::write(SESSION,format!("{} {start}",child.id())) {
                    eprintln!("CarPlay: could not track receiver: {e}");
                }
            }
            if let Some(rc)=monitor(&mut child,key,false)? {
                last=if since.elapsed().as_secs()<4 {"failed"}else{"exited"};
                eprintln!("CarPlay receiver exited ({rc}), returning to standby");
            } else {last="idle"}
            let _=fs::remove_file(SESSION);
        }
        Ok(())
    }
    pub fn run()->io::Result<()> {
        let uid=unsafe{geteuid()};
        let args:Vec<_>=env::args().skip(1).collect();
        match args.as_slice() {
            [mode] if mode=="--watch" && uid==0 => supervise(),
            [mode,last] if mode=="--standby" && uid==65534 && matches!(last.as_str(),"idle"|"failed"|"exited")=>{
                // Drop the idle socket if our parent exits unexpectedly.
                if unsafe{prctl(1,TERM,0usize,0usize,0usize)} != 0 || unsafe{getppid()}<=1 {
                    return Err(io::ErrorKind::BrokenPipe.into());
                }
                crate::gate::wait(last)?;
                std::process::exit(CLICK)
            }
            _=> Err(io::ErrorKind::PermissionDenied.into()),
        }
    }
}
#[cfg(target_os="linux")]
fn main()->std::io::Result<()> {linux::run()}

#[cfg(all(not(target_os="linux"),not(test)))]
fn main(){panic!("Requires Linux.")}
