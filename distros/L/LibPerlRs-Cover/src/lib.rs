//! LibPerlRs::Cover: collect statement, subroutine,
//! branch and condition coverage with libperl-rs and write it as a
//! Devel::Cover 1.52 database, so that Devel::Cover's own `cover`
//! reports on it.
//!
//! While the program runs, the only work is a table update per
//! statement and per logical op (pp hooks). What Devel::Cover does
//! through B at the end of each process — finding the subs, walking
//! their op trees, numbering what it finds — happens here natively,
//! in `_report`. B::Deparse is still asked for the wording of
//! branches and conditions, but only about subs the database has no
//! record of (LibPerlRs::Cover::Deparse).

#![allow(non_snake_case)]
#![allow(static_mut_refs)]

mod out;

use std::collections::{HashMap, HashSet};
use std::ffi::OsStr;
use std::fs;
use std::io::{Read, Seek, SeekFrom, Write};
use std::os::raw::c_char;
use std::os::unix::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use libperl_rs::{
    opcode, perl_hook, xs_boot, xs_sub, Cop, Cv, CvOrigin, CvWalker, Op, OpFreeHook, Perl, Phase,
    PpAddr, PpHook, StashWalker, Sv, Want, IV, OP,
};
use out::{map, V};

/// Name of the per-run file, i.e. Devel::Cover's database version.
const DB_FILE: &str = "cover.14";

// ---------------------------------------------------------------
// Run time: counts keyed by op address.

#[derive(Clone, Copy)]
struct Slot<const N: usize> {
    addr: usize,
    v: [u64; N],
}

/// Open-addressing table from op address to `N` counters.
struct Table<const N: usize> {
    slots: Vec<Slot<N>>,
    used: usize,
    shift: u32,
}

impl<const N: usize> Table<N> {
    const EMPTY: Slot<N> = Slot { addr: 0, v: [0; N] };

    fn new() -> Self {
        let bits = 12;
        Table { slots: vec![Self::EMPTY; 1 << bits], used: 0, shift: 64 - bits }
    }

    #[inline]
    fn index(&self, addr: usize) -> usize {
        ((addr as u64 >> 3).wrapping_mul(0x9E37_79B9_7F4A_7C15) >> self.shift) as usize
    }

    /// The counters of `addr`, made if need be.
    #[inline]
    fn slot(&mut self, addr: usize) -> &mut [u64; N] {
        let mask = self.slots.len() - 1;
        let mut i = self.index(addr);
        loop {
            let a = unsafe { self.slots.get_unchecked(i).addr };
            if a == addr {
                break;
            }
            if a == 0 {
                i = self.insert(addr, i);
                break;
            }
            i = (i + 1) & mask;
        }
        unsafe { &mut self.slots.get_unchecked_mut(i).v }
    }

    #[cold]
    fn insert(&mut self, addr: usize, at: usize) -> usize {
        self.slots[at] = Slot { addr, v: [0; N] };
        self.used += 1;
        if self.used * 2 > self.slots.len() {
            self.grow();
            return self.find(addr).unwrap_or(at);
        }
        at
    }

    fn grow(&mut self) {
        let old = std::mem::take(&mut self.slots);
        self.shift -= 1;
        self.slots = vec![Self::EMPTY; old.len() * 2];
        let mask = self.slots.len() - 1;
        for s in old.into_iter().filter(|s| s.addr != 0) {
            let mut i = self.index(s.addr);
            while self.slots[i].addr != 0 {
                i = (i + 1) & mask;
            }
            self.slots[i] = s;
        }
    }

    fn find(&self, addr: usize) -> Option<usize> {
        let mask = self.slots.len() - 1;
        let mut i = self.index(addr);
        loop {
            let s = &self.slots[i];
            if s.addr == addr {
                return Some(i);
            }
            if s.addr == 0 {
                return None;
            }
            i = (i + 1) & mask;
        }
    }

    fn vals(&self, addr: usize) -> [u64; N] {
        self.find(addr).map_or([0; N], |i| self.slots[i].v)
    }

    fn reset(&mut self) {
        for s in &mut self.slots {
            s.v = [0; N];
        }
    }

    /// The op at `addr` is being freed: whatever is compiled at this
    /// address next is a different op.
    fn forget(&mut self, addr: usize) {
        if let Some(i) = self.find(addr) {
            self.slots[i].v = [0; N];
        }
    }
}

impl Table<1> {
    #[inline]
    fn bump(&mut self, addr: usize) {
        self.slot(addr)[0] += 1;
    }

    fn get(&self, addr: usize) -> u64 {
        self.vals(addr)[0]
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Format {
    Json,
    Sereal,
}

struct State {
    table: Table<1>,
    /// Whether branches and conditions are collected too.
    decisions: bool,
    /// Whether time is: nanoseconds by statement, and the statement
    /// the clock is running for.
    timed: bool,
    /// Whether pod coverage is, and the options Pod::Coverage is
    /// asked with ("also_private-xx"): its answers are kept in the
    /// database and hold for these options only.
    pod: bool,
    pod_options: String,
    time: Table<1>,
    last_stmt: usize,
    last_time: Instant,
    /// `?:` / if-else, by op: times the condition was true, false.
    branch: Table<2>,
    /// `&&`, `||`, `//`, `xor` and their assigning forms, by op:
    /// Devel::Cover's "conditional array" —
    /// 0: 1 while an xor whose first operand was true is pending,
    /// 1: second operand evaluated and false,
    /// 2: second operand evaluated and true,
    /// 3: short-circuited (xor: second operand false),
    /// 4: xor, second operand true,
    /// 5: 1 when last run in void context.
    cond: Table<6>,
    /// Ops whose `op_ppaddr` is [`rs_get_condition`] for the moment,
    /// waiting to read the value of a second operand.
    pending: AddrMap<Pending>,
    /// Logops whose second operand's value the op at this address is
    /// about to test: its hook settles them (see rs_get_condition).
    chained: Option<(usize, Conds)>,
    /// What LibPerlRs::Cover::Deparse said, by op address, and the
    /// op tree roots it was asked about.
    pool: HashMap<usize, Described>,
    described: HashSet<usize>,
    /// What LibPerlRs::Cover::Pod said: whether the sub with this op
    /// tree root is documented. No entry: not a sub Pod::Coverage
    /// has an opinion on.
    pods: HashMap<usize, bool>,
    /// Directory the program was started in; file names in the
    /// database are relative to it.
    dir: PathBuf,
    db: PathBuf,
    format: Format,
    /// Library directories whose files are not reported, each with a
    /// trailing slash.
    inc: Vec<Vec<u8>>,
    blib: bool,
    /// There are -ignore / +ignore patterns. They are Perl's to match:
    /// `judged` is what LibPerlRs::Cover::Ignore::judge said of each file
    /// name asked about so far, true for a file to leave out.
    ignore: bool,
    judged: HashMap<Vec<u8>, bool>,
    start: f64,
    script: String,
    os: String,
    perl_version: String,
    /// The INIT and END blocks, each with a reference of ours: perl
    /// takes them off its lists as it runs them.
    inits: Vec<Cv>,
    ends: Vec<Cv>,
    /// Subs of reported files as they were when the main program
    /// started, each with a reference of ours: a sub the program
    /// later redefines or deletes is still reported.
    kept: Vec<Cv>,
    done: bool,
}

/// A few op addresses, without a heap allocation for the usual few.
#[derive(Default)]
struct Conds {
    n: usize,
    few: [usize; 3],
    more: Vec<usize>,
}

impl Conds {
    #[inline]
    fn push(&mut self, op: usize) {
        if self.n < self.few.len() {
            self.few[self.n] = op;
            self.n += 1;
        } else {
            self.more.push(op);
        }
    }

    #[inline]
    fn iter(&self) -> impl Iterator<Item = usize> + '_ {
        self.few[..self.n].iter().chain(&self.more).copied()
    }
}

/// Hashes an op address by one multiplication.
#[derive(Default)]
struct AddrHasher(u64);

impl std::hash::Hasher for AddrHasher {
    fn finish(&self) -> u64 {
        self.0
    }
    fn write(&mut self, bytes: &[u8]) {
        for &b in bytes {
            self.0 = (self.0 ^ b as u64).wrapping_mul(0x100_0000_01b3);
        }
    }
    #[inline]
    fn write_usize(&mut self, n: usize) {
        self.0 = (n as u64 >> 3).wrapping_mul(0x9E37_79B9_7F4A_7C15);
    }
}

type AddrMap<V> = HashMap<usize, V, std::hash::BuildHasherDefault<AddrHasher>>;

/// See [`State::pending`].
struct Pending {
    /// What the op ran before.
    orig: PpAddr,
    /// The logops waiting for this op.
    conds: Conds,
    /// Read definedness instead of truth.
    dor: bool,
}

/// One branch or condition as B::Deparse sees it.
struct Described {
    /// Position in the order Devel::Cover would have met them.
    seq: usize,
    /// Address of the statement it is reported at.
    cop: usize,
    what: What,
}

#[derive(Clone)]
enum What {
    Branch { text: String },
    Cond { op: String, left: String, right: String },
}

static mut ST: Option<State> = None;
/// The state while counting is paused: the hooks find `ST` empty.
static mut PAUSED: Option<State> = None;
static NEXTSTATE: PpHook = PpHook::new();
static PADRANGE: PpHook = PpHook::new();
static EXEC: PpHook = PpHook::new();
static OPFREE: OpFreeHook = OpFreeHook::new();

#[perl_hook]
fn rs_nextstate(perl: &Perl) -> *mut OP {
    unsafe {
        if let Some(st) = ST.as_mut() {
            st.table.bump(perl.current_op().unwrap_unchecked().as_ptr() as usize);
        }
        NEXTSTATE.call_original(perl)
    }
}

/// The nextstate hook under `-coverage time`: the time from one
/// statement to the next goes to the first, as in Devel::Cover.
#[perl_hook]
fn rs_nextstate_timed(perl: &Perl) -> *mut OP {
    unsafe {
        if let Some(st) = ST.as_mut() {
            let addr = perl.current_op().unwrap_unchecked().as_ptr() as usize;
            st.table.bump(addr);
            let now = Instant::now();
            if st.last_stmt != 0 {
                st.time.slot(st.last_stmt)[0] += now.duration_since(st.last_time).as_nanos() as u64;
            }
            st.last_stmt = addr;
            st.last_time = now;
        }
        NEXTSTATE.call_original(perl)
    }
}

/// `my ($a, $b); my $c; my @d;` — one padrange op does the work of
/// several statements, and perl no longer runs their nextstates.
/// Count them here, the way Devel::Cover does.
#[perl_hook]
fn rs_padrange(perl: &Perl) -> *mut OP {
    unsafe {
        if let Some(st) = ST.as_mut() {
            let op = perl.current_op().unwrap_unchecked();
            let next = op.next().map_or(std::ptr::null_mut(), |o| o.as_ptr());
            let nextstate = opcode::OP_NEXTSTATE as u32;
            let mut skipped = [0usize; 8];
            let mut n = 0;
            let mut cur = op.sibling();
            for _ in 0..64 {
                let Some(o) = cur else { break };
                if o.as_ptr() == next {
                    break;
                }
                let t = o.op_type_raw();
                if t == opcode::OP_ENTERSUB as u32 {
                    n = 0; // a padrange that prepares a sub call
                    break;
                }
                if t == nextstate && n < skipped.len() {
                    skipped[n] = o.as_ptr() as usize;
                    n += 1;
                }
                cur = o.next();
            }
            for &addr in &skipped[..n] {
                st.table.bump(addr);
            }
        }
        PADRANGE.call_original(perl)
    }
}

/// `exec` replaces the process, so no END block will run: report now.
#[perl_hook]
fn rs_exec(perl: &Perl) -> *mut OP {
    unsafe {
        if ST.as_ref().is_some_and(|st| !st.done) {
            // Through Perl: describing new subs takes B::Deparse.
            let _ = perl.call_pv("LibPerlRs::Cover::_finish", &[], Want::Void);
            // Should the exec fail, the END block reports the rest.
            if let Some(st) = ST.as_mut() {
                st.done = false;
                st.table.reset();
                st.branch.reset();
                st.cond.reset();
                st.time.reset();
                st.last_stmt = 0;
                st.start = now();
            }
        }
        EXEC.call_original(perl)
    }
}

#[perl_hook]
fn rs_opfree(perl: &Perl, op: *mut OP) {
    unsafe {
        if let Some(st) = ST.as_mut() {
            let t = Op::from_raw_unchecked(op).op_type_raw();
            if t == opcode::OP_NEXTSTATE as u32 {
                st.table.forget(op as usize);
                if st.timed {
                    st.time.forget(op as usize);
                    if st.last_stmt == op as usize {
                        st.last_stmt = 0;
                    }
                }
            } else if st.decisions {
                if t == COND_EXPR {
                    st.branch.forget(op as usize);
                } else if is_logop(t) {
                    st.cond.forget(op as usize);
                }
                if !st.pending.is_empty() {
                    st.pending.remove(&(op as usize));
                }
            }
        }
        OPFREE.call_previous(perl, op)
    }
}

// ---------------------------------------------------------------
// Run time: branches and conditions. This is Devel::Cover 1.52's
// cover_cond / cover_logop / get_condition, with one difference: the
// truth of the first operand is read from where the op went rather
// than by looking at the value a second time, so that an overloaded
// `bool` or a tied variable is not asked twice.

const AND: u32 = opcode::OP_AND as u32;
const OR: u32 = opcode::OP_OR as u32;
const DOR: u32 = opcode::OP_DOR as u32;
const XOR: u32 = opcode::OP_XOR as u32;
const ANDASSIGN: u32 = opcode::OP_ANDASSIGN as u32;
const ORASSIGN: u32 = opcode::OP_ORASSIGN as u32;
const DORASSIGN: u32 = opcode::OP_DORASSIGN as u32;
const COND_EXPR: u32 = opcode::OP_COND_EXPR as u32;
const NULL: u32 = opcode::OP_NULL as u32;

fn is_logop(t: u32) -> bool {
    matches!(t, AND | OR | DOR | XOR | ANDASSIGN | ORASSIGN | DORASSIGN)
}

#[inline]
unsafe fn op_type(op: *const OP) -> u32 {
    unsafe { Op::from_raw_unchecked(op).op_type_raw() }
}

/// `op_other` of an op the caller knows to be a LOGOP: every hook
/// here runs on one, by the op type it was installed for.
#[inline]
unsafe fn op_other(op: *const OP) -> *mut OP {
    unsafe { ptr(Op::from_raw_unchecked(op).other_unchecked()) }
}

#[inline]
unsafe fn op_next(op: *const OP) -> *mut OP {
    unsafe { ptr(Op::from_raw_unchecked(op).next()) }
}

#[inline]
unsafe fn ptr(op: Option<Op>) -> *mut OP {
    op.map_or(std::ptr::null_mut(), |o| o.as_ptr())
}

/// The value on top of the stack, as a boolean (`defined`: as
/// defined-or sees it). An object with overloading counts as true:
/// the program may never ask it, so neither do we.
fn top_truth(perl: &Perl, defined: bool) -> bool {
    let Some(sv) = perl.stack_top() else { return false };
    if defined {
        return sv.is_ok();
    }
    if sv.is_rok() && sv.has_amagic() {
        return true;
    }
    sv.is_true(perl)
}

/// The truth of a value the op about to run will test, taken the one
/// time the program takes it: when asking runs code — an overloaded
/// `bool`, a tied variable — the plain boolean is left in its place
/// for the op to find. `depth`: 0 for the top of the stack, 1 for the
/// value below it (the first operand of an xor).
unsafe fn truth_once(perl: &Perl, depth: usize) -> bool {
    let Some(sv) = perl.stack_peek(depth) else { return false };
    let asks = (sv.is_rok() && sv.has_amagic()) || sv.is_gmagical();
    let truth = sv.is_true(perl);
    if asks {
        let plain: Sv = perl.bool_sv(truth);
        unsafe { perl.set_stack_peek(depth, plain) };
    }
    truth
}

/// The conditions [`rs_get_condition`] left for `op` to settle, if
/// `op` is the one they were left for.
unsafe fn take_chained(op: *mut OP) -> Option<Conds> {
    unsafe {
        let st = ST.as_mut()?;
        let (target, conds) = st.chained.take()?;
        (target == op as usize).then_some(conds)
    }
}

/// The pp function perl would give an op of this type now.
unsafe fn default_ppaddr(op: *const OP) -> PpAddr {
    let code = unsafe { Op::from_raw_unchecked(op) }.opcode().unwrap_or(opcode::OP_NULL);
    PpHook::current(code)
}

/// For `if ($a || $b)` and `unless ($a && $b)` the peephole optimiser
/// lets the inner logop jump past the outer one. Finds the op that
/// was jumped over, if any (Devel::Cover's find_skipped_conditional).
unsafe fn find_skipped(o: *mut OP) -> Option<*mut OP> {
    unsafe {
        let t = op_type(o);
        if t != OR && t != AND {
            return None;
        }
        let mut right = Op::from_raw_unchecked(o).first()?.sibling()?;
        while let Some(s) = right.sibling() {
            right = s;
        }
        let mut next = ptr(right.next());
        while !next.is_null() && op_type(next) == NULL {
            next = op_next(next);
        }
        if next.is_null() || next == o {
            return None;
        }
        let nt = op_type(next);
        if (nt != OR && nt != AND) || nt == t {
            return None;
        }
        if Op::from_raw_unchecked(next).want() != Some(Want::Void) {
            return None;
        }
        let other = op_other(next);
        if other.is_null() || op_next(o).is_null() || other != op_next(o) {
            return None;
        }
        Some(next)
    }
}

#[perl_hook]
fn rs_cond_expr(perl: &Perl) -> *mut OP {
    unsafe {
        let op = perl.current_op().unwrap_unchecked().as_ptr();
        let chained = take_chained(op);
        let other = op_other(op);
        // Both arms empty: the path says nothing, look at the value.
        let before = (other == op_next(op)).then(|| truth_once(perl, 0));
        let next = COND.call_original(perl);
        if let Some(st) = ST.as_mut() {
            let truth = before.unwrap_or(next == other);
            st.branch.slot(op as usize)[!truth as usize] += 1;
            if let Some(conds) = chained {
                resolve(&mut st.cond, &conds, if truth { 2 } else { 1 }, false);
            }
        }
        next
    }
}

#[inline]
unsafe fn cover_logop(perl: &Perl, hook: &PpHook) -> *mut OP {
    unsafe {
        let raw = perl.current_op().unwrap_unchecked().as_ptr();
        let chained = take_chained(raw);
        let next = cover_logop_op(perl, hook);
        if let Some(conds) = chained
            && let Some(st) = ST.as_mut()
        {
            // `and` goes on to its second operand when the first is
            // true, `or` when it is false.
            let truth = (next == op_other(raw)) == (op_type(raw) == AND);
            resolve(&mut st.cond, &conds, if truth { 2 } else { 1 }, false);
        }
        next
    }
}

#[inline]
unsafe fn cover_logop_op(perl: &Perl, hook: &PpHook) -> *mut OP {
    unsafe {
        let op = perl.current_op().unwrap_unchecked();
        let raw = op.as_ptr();
        let t = op.op_type_raw();
        let Some(first) = op.first() else { return hook.call_original(perl) };
        if first.op_type_raw() == opcode::OP_ITER as u32 {
            return hook.call_original(perl); // a loop
        }
        let xor = t == XOR;
        let by_defined = t == DOR || t == DORASSIGN;
        let void = !matches!(t, ANDASSIGN | ORASSIGN | DORASSIGN)
            && perl.gimme() == Want::Void;
        let other = if xor { std::ptr::null_mut() } else { op_other(raw) };
        let after = op_next(raw);
        // xor does not branch, and a logop whose two ways out are the
        // same op tells nothing by where it goes.
        let before = if xor {
            // Both operands are on the stack. Devel::Cover notes the
            // truth of the top one, the second operand.
            truth_once(perl, 1);
            Some(truth_once(perl, 0))
        } else if other != after {
            None
        } else if by_defined {
            Some(top_truth(perl, true))
        } else {
            Some(truth_once(perl, 0))
        };

        let next = hook.call_original(perl);

        // Not held across the call: the op may have run Perl code.
        let Some(st) = ST.as_mut() else { return next };
        let evaluated = xor
            || match before {
                Some(left) => left == matches!(t, AND | ANDASSIGN),
                None => next == other,
            };
        st.cond.slot(raw as usize)[5] = void as u64;
        let Some(right) = first.sibling() else { return next };

        if evaluated {
            let jumps = matches!(
                right.opcode(),
                Some(
                    opcode::OP_NEXT
                        | opcode::OP_LAST
                        | opcode::OP_REDO
                        | opcode::OP_GOTO
                        | opcode::OP_RETURN
                        | opcode::OP_DIE
                )
            );
            if void || jumps {
                // Nobody will look at the second operand's value.
                st.cond.slot(raw as usize)[2] += 1;
                return next;
            }
            if xor && before == Some(true) {
                st.cond.slot(raw as usize)[0] = 1;
            }
            // The op that finds the second operand's value on the
            // stack. It runs get_condition first, once.
            let mut reader = if xor { after } else { ptr(right.next()) };
            while !reader.is_null() && op_type(reader) == NULL {
                reader = op_next(reader);
            }
            if reader.is_null() {
                return next;
            }
            let hijack: PpAddr = rs_get_condition;
            let was = Op::from_raw_unchecked(reader).set_ppaddr(hijack);
            let entry = st.pending.entry(reader as usize).or_insert_with(|| Pending {
                // Ours already, with the entry gone: what the op had
                // before is lost.
                orig: was
                    .filter(|f| *f as usize != hijack as usize)
                    .unwrap_or_else(|| default_ppaddr(reader)),
                conds: Conds::default(),
                dor: false,
            });
            entry.conds.push(raw as usize);
            entry.dor = by_defined && op_type(reader) == opcode::OP_NEXTSTATE as u32;
        } else {
            // Short circuit. A chain `a || b || c` stopped by `a`
            // leaves all its logops at once.
            let mut up = ptr(right.next());
            for _ in 0..256 {
                if up.is_null() || op_type(up) != t {
                    break;
                }
                st.cond.slot(up as usize)[3] += 1;
                if op_next(up) == after {
                    break;
                }
                up = ptr(Op::from_raw_unchecked(up).first().and_then(|f| f.sibling()).and_then(|s| s.next()));
            }
            st.cond.slot(raw as usize)[3] += 1;
            let mut skipped = raw;
            for _ in 0..256 {
                let Some(s) = find_skipped(skipped) else { break };
                st.cond.slot(s as usize)[2] += 1;
                skipped = s;
            }
        }
        next
    }
}

/// Credit the logops waiting in `conds` with the value their second
/// operand had (`value`: 1 false, 2 true), or with "false" when the
/// program ended before it was read (Devel::Cover's add_condition).
fn resolve(cond: &mut Table<6>, conds: &Conds, mut value: usize, last: bool) {
    for op in conds.iter() {
        let c = cond.slot(op);
        let first_was_true = c[0] == 1;
        c[0] = 0;
        if last {
            value = 1;
        }
        if first_was_true {
            value += 2; // an xor
        }
        if value <= 4 {
            c[value] += 1;
        }
    }
}

/// Stands in for the pp function of the op that follows a second
/// operand: read the operand's value, put the real function back and
/// have the op run again.
#[perl_hook]
fn rs_get_condition(perl: &Perl) -> *mut OP {
    unsafe {
        let op = perl.current_op().unwrap_unchecked().as_ptr();
        let t = op_type(op);
        let entry = ST.as_mut().and_then(|st| st.pending.remove(&(op as usize)));
        let this = Op::from_raw_unchecked(op);
        let Some(entry) = entry else {
            this.set_ppaddr(default_ppaddr(op));
            return op;
        };
        this.set_ppaddr(entry.orig);
        // When this op is about to test the value and branch on it,
        // let it say what the value was: exact even for an object
        // with an overloaded `bool`, which top_truth takes for true.
        let by_defined = entry.dor || t == DOR || t == DORASSIGN;
        let tests: Option<PpAddr> = match t {
            AND => Some(rs_and),
            OR => Some(rs_or),
            COND_EXPR => Some(rs_cond_expr),
            _ => None,
        };
        if !by_defined
            && let Some(hook) = tests
            && entry.orig as usize == hook as usize
            && op_other(op) != op_next(op)
            && let Some(st) = ST.as_mut()
        {
            st.chained = Some((op as usize, entry.conds));
            return op;
        }
        let truth = top_truth(perl, by_defined);
        if let Some(st) = ST.as_mut() {
            resolve(&mut st.cond, &entry.conds, if truth { 2 } else { 1 }, false);
        }
        op
    }
}

/// The second operands nobody read — the program left the sub, or
/// ended — count as false (Devel::Cover's finalise_conditions).
fn finalise_conditions(st: &mut State) {
    for (op, entry) in std::mem::take(&mut st.pending) {
        unsafe { Op::from_raw_unchecked(op as *const OP).set_ppaddr(entry.orig) };
        resolve(&mut st.cond, &entry.conds, 0, true);
    }
}

macro_rules! logop_hooks {
    ($($slot:ident $name:ident;)*) => {$(
        static $slot: PpHook = PpHook::new();
        #[perl_hook]
        fn $name(perl: &Perl) -> *mut OP {
            unsafe { cover_logop(perl, &$slot) }
        }
    )*};
}

static COND: PpHook = PpHook::new();
logop_hooks! {
    H_AND rs_and;
    H_OR rs_or;
    H_DOR rs_dor;
    H_XOR rs_xor;
    H_ANDASSIGN rs_andassign;
    H_ORASSIGN rs_orassign;
    H_DORASSIGN rs_dorassign;
}

/// With LIBPERLRS_COVER_TIMING set, say how long a phase took.
fn timing(what: &str, since: f64) {
    if std::env::var_os("LIBPERLRS_COVER_TIMING").is_some() {
        eprintln!("LibPerlRs::Cover: {what} {:.2} ms", (now() - since) * 1000.0);
    }
}

fn now() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |d| d.as_secs_f64())
}

/// Start collecting. Returns an error message, or "".
#[xs_sub]
fn _start(
    my_perl: &Perl,
    db: &str,
    format: &str,
    inc: &str,
    blib: IV,
    ignore: IV,
    decisions: IV,
    timed: IV,
    pod: IV,
    pod_options: &str,
    script: &str,
    os: &str,
    perl_version: &str,
) -> String {
    unsafe {
        if ST.is_some() {
            return String::new();
        }
    }
    let format = match format {
        "JSON" => Format::Json,
        "Sereal" => Format::Sereal,
        other => return format!("DB format {other} is not supported (JSON or Sereal)"),
    };
    let dir = match std::env::current_dir() {
        Ok(d) => d,
        Err(e) => return format!("can't get the current directory: {e}"),
    };
    let db = dir.join(db);
    if let Err(e) = fs::create_dir_all(&db) {
        return format!("can't mkdir {}: {e}", db.display());
    }
    let db = fs::canonicalize(&db).unwrap_or(db);

    let mut incs = Vec::new();
    for p in inc.split('\n').filter(|p| !p.is_empty() && *p != ".") {
        let Ok(p) = fs::canonicalize(p) else { continue };
        if !p.is_dir() || p.starts_with(&dir) {
            continue; // a library inside the project is code under test
        }
        let mut b = p.as_os_str().as_bytes().to_vec();
        b.push(b'/');
        if !incs.contains(&b) {
            incs.push(b);
        }
    }

    unsafe {
        ST = Some(State {
            table: Table::new(),
            decisions: decisions != 0,
            timed: timed != 0,
            pod: pod != 0,
            pod_options: pod_options.replace(['\t', '\n', ' '], "_"),
            time: Table::new(),
            last_stmt: 0,
            last_time: Instant::now(),
            branch: Table::new(),
            cond: Table::new(),
            pending: AddrMap::default(),
            chained: None,
            pool: HashMap::new(),
            described: HashSet::new(),
            pods: HashMap::new(),
            dir,
            db,
            format,
            inc: incs,
            blib: blib != 0,
            ignore: ignore != 0,
            judged: HashMap::new(),
            start: now(),
            script: script.to_string(),
            os: os.to_string(),
            perl_version: perl_version.to_string(),
            inits: Vec::new(),
            ends: Vec::new(),
            kept: Vec::new(),
            done: false,
        });
        // BEGIN and CHECK blocks are freed after they ran unless
        // perl is told to keep them.
        my_perl.save_begin_blocks(true);
        let nextstate: PpAddr = if timed != 0 { rs_nextstate_timed } else { rs_nextstate };
        NEXTSTATE.install(my_perl, opcode::OP_NEXTSTATE, nextstate);
        PADRANGE.install(my_perl, opcode::OP_PADRANGE, rs_padrange);
        EXEC.install(my_perl, opcode::OP_EXEC, rs_exec);
        OPFREE.install(my_perl, rs_opfree);
        if decisions != 0 {
            COND.install(my_perl, opcode::OP_COND_EXPR, rs_cond_expr);
            H_AND.install(my_perl, opcode::OP_AND, rs_and);
            H_OR.install(my_perl, opcode::OP_OR, rs_or);
            H_DOR.install(my_perl, opcode::OP_DOR, rs_dor);
            H_XOR.install(my_perl, opcode::OP_XOR, rs_xor);
            H_ANDASSIGN.install(my_perl, opcode::OP_ANDASSIGN, rs_andassign);
            H_ORASSIGN.install(my_perl, opcode::OP_ORASSIGN, rs_orassign);
            H_DORASSIGN.install(my_perl, opcode::OP_DORASSIGN, rs_dorassign);
        }
    }
    String::new()
}

/// Called from this module's INIT block, the first to run: remember
/// the INIT and END blocks before perl takes them off its lists, and
/// the subs of the reported files before the program can replace
/// them.
///
/// Returns the files met that -ignore / +ignore have not been asked
/// about, as `unjudged_text` writes them: answer with `_judged`.
#[xs_sub]
fn _snapshot(my_perl: &Perl) -> String {
    let Some(st) = (unsafe { ST.as_mut() }) else { return String::new() };
    let t0 = now();
    st.inits = my_perl.special_blocks(Phase::Init).iter().map(Cv::refcnt_inc).collect();
    st.ends = my_perl.special_blocks(Phase::End).iter().map(Cv::refcnt_inc).collect();

    let mut kept = Vec::new();
    let mut report = Report::new(my_perl, st);
    StashWalker::new(my_perl).walk_cvs("main", &mut |cv| {
        if !cv.is_xsub()
            && let Some(cop) = cv.first_cop(my_perl)
            && report.locate(cop).is_some()
        {
            kept.push(cv.refcnt_inc());
        }
    });
    let unjudged = unjudged_text(&report.unjudged);
    st.kept = kept;
    timing("INIT", t0);
    unjudged
}

fn unescape(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars();
    while let Some(c) = chars.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        match chars.next() {
            Some('t') => out.push('\t'),
            Some('n') => out.push('\n'),
            Some('r') => out.push('\r'),
            Some(other) => out.push(other),
            None => {}
        }
    }
    out
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex(s: &str) -> Option<Vec<u8>> {
    if s.len() % 2 != 0 {
        return None;
    }
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(s.get(i..i + 2)?, 16).ok()).collect()
}

/// The files to ask LibPerlRs::Cover::Ignore::judge about, one "f\t<name in hex>" a
/// line.
fn unjudged_text(names: &[Vec<u8>]) -> String {
    names.iter().map(|n| format!("f\t{}", hex(n))).collect::<Vec<_>>().join("\n")
}

/// The answers of LibPerlRs::Cover::Ignore::judge to what `_snapshot` asked.
#[xs_sub]
fn _judged(_my_perl: &Perl, text: &str) {
    if let Some(st) = unsafe { ST.as_mut() } {
        take_described(st, text);
    }
}

/// Take in what LibPerlRs::Cover::Ignore::judge,
/// LibPerlRs::Cover::Deparse::describe and
/// LibPerlRs::Cover::Pod::describe returned.
fn take_described(st: &mut State, text: &str) {
    for line in text.lines() {
        let f: Vec<&str> = line.split('\t').collect();
        let addr = |i: usize| f.get(i).and_then(|s| s.parse::<usize>().ok());
        let what = match (f[0], f.len()) {
            ("r", 2) => {
                if let Some(root) = addr(1) {
                    st.described.insert(root);
                }
                continue;
            }
            ("f", 3) => {
                if let Some(name) = unhex(f[1]) {
                    st.judged.insert(name, f[2] == "1");
                }
                continue;
            }
            ("p", 3) => {
                if let Some(root) = addr(1) {
                    st.pods.insert(root, f[2] == "1");
                }
                continue;
            }
            ("b", 4) => What::Branch { text: f[3].to_string() },
            ("c", 6) => What::Cond { op: f[3].to_string(), left: f[4].to_string(), right: f[5].to_string() },
            _ => continue,
        };
        let (Some(op), Some(cop)) = (addr(1), addr(2)) else { continue };
        let seq = st.pool.len();
        st.pool.entry(op).or_insert(Described { seq, cop, what });
    }
}

/// Called from this module's END block, the last to run, and before
/// an exec. Returns "" when the database is written; "?" and a list
/// of subs when the database has no description of their branches
/// and conditions yet — call again with what
/// LibPerlRs::Cover::Deparse::describe makes of the list; anything
/// else is an error message.
#[xs_sub]
fn _report(my_perl: &Perl, described: &str) -> String {
    let Some(st) = (unsafe { ST.as_mut() }) else { return String::new() };
    if st.done {
        return String::new();
    }
    let t0 = now();
    take_described(st, described);
    finalise_conditions(st);
    if st.timed && st.last_stmt != 0 {
        // The last statement the program ran: no other follows it.
        st.time.slot(st.last_stmt)[0] += st.last_time.elapsed().as_nanos() as u64;
        st.last_stmt = 0;
    }
    let result = Report::new(my_perl, st).run();
    timing("END", t0);
    match result {
        Ok((files, _)) if !files.is_empty() => format!("?\n{}", unjudged_text(&files)),
        Ok((_, needs)) if needs.is_empty() => {
            st.done = true;
            String::new()
        }
        Ok((_, needs)) => {
            let mut out = String::from("?");
            let mut seen = HashSet::new();
            for code in needs {
                let root = code.root.as_ptr() as usize;
                if seen.insert(root) {
                    out.push_str(&format!(
                        "\n{}\t{}\t{}\t{}{}",
                        if code.main { "m" } else { "s" },
                        root,
                        code.cv,
                        if code.wants { "d" } else { "" },
                        if code.pod { "p" } else { "" },
                    ));
                }
            }
            out
        }
        Err(e) => e,
    }
}

/// Stop counting (`on`) or go on. What LibPerlRs::Cover::Deparse
/// loads and runs at the end of the process is not the program's
/// doing: an `@INC` hook of the program's, say, must not be seen
/// called for it.
#[xs_sub]
fn _pause(_my_perl: &Perl, on: IV) {
    unsafe {
        if on != 0 {
            if ST.is_some() {
                PAUSED = ST.take();
            }
        } else if PAUSED.is_some() {
            ST = PAUSED.take();
        }
    }
}

// ---------------------------------------------------------------
// End of the process: find the code, number its statements, write.

/// One sub (or the main program, or a phase block) as far as one
/// file is concerned: the unit Devel::Cover's structure files record
/// the start offsets of.
struct Unit {
    line: u32,
    name: String,
    /// Call count, when the unit is listed under the subroutine
    /// criterion.
    sub: Option<u64>,
    /// (line, count, nanoseconds) of each statement, in op tree order.
    stmts: Vec<(u32, u64, u64)>,
    code: Code,
    /// The branches and conditions of this unit as just described by
    /// B::Deparse; empty when nobody asked.
    fresh: Vec<Dec>,
    /// Whether Pod::Coverage, just asked, finds the sub documented.
    fresh_pod: Option<bool>,
}

/// The code a unit was made from.
#[derive(Clone, Copy)]
struct Code {
    root: Op,
    cv: usize,
    main: bool,
    /// There are ops in it that can be a branch or a condition.
    wants: bool,
    /// It is a sub Pod::Coverage is to be asked about.
    pod: bool,
    /// B::Deparse and Pod::Coverage, as wanted, have been over it in
    /// this process.
    described: bool,
}

/// One branch or condition of a unit, as the structure records it.
#[derive(Clone)]
struct Dec {
    /// Which op: its position in `Op::walk` from the unit's root, and
    /// its type as a check.
    idx: usize,
    optype: u32,
    line: u32,
    /// Texts still escaped as LibPerlRs::Cover::Deparse wrote them.
    what: What,
    /// For a condition, Devel::Cover's name for its shape: "or_3".
    ty: String,
}

/// Devel::Cover's `$Const_right`: second operands whose value says
/// nothing, so that the condition has two outcomes instead of three.
fn const_right(op: Op) -> bool {
    let Some(mut right) = op.first().and_then(|f| f.sibling()) else { return false };
    if right.opcode() == Some(opcode::OP_SASSIGN)
        && let Some(f) = right.first()
    {
        right = f;
    }
    matches!(
        right.name(),
        Some(
            "const" | "srefgen" | "refgen" | "gelem" | "die" | "undef" | "bless" | "anonlist"
                | "anonhash" | "emptyavhv" | "scalar" | "return" | "last" | "next" | "redo" | "goto"
        )
    )
}

/// The counts Devel::Cover reports for a condition, from its
/// conditional array (add_condition_cover).
fn cond_counts(op: Op, c: [u64; 6]) -> (&'static str, Vec<u64>) {
    match op.op_type_raw() {
        XOR => ("xor", vec![c[3], c[2], c[4], c[1]]),
        t => {
            let name = if matches!(t, AND | ANDASSIGN) { "and" } else { "or" };
            if c[5] != 0 || const_right(op) {
                (name, vec![c[3], c[1] + c[2]])
            } else if name == "or" {
                (name, vec![c[3], c[2], c[1]])
            } else {
                (name, vec![c[3], c[1], c[2]])
            }
        }
    }
}

/// This run's counts for one branch or condition. `op` is None when
/// the op tree is not the one the structure was made from.
fn dec_counts(st: &State, dec: &Dec, op: Option<Op>) -> Vec<u64> {
    match (&dec.what, op) {
        (What::Branch { .. }, None) => vec![0, 0],
        (What::Branch { .. }, Some(op)) => {
            let addr = op.as_ptr() as usize;
            if dec.optype == COND_EXPR {
                st.branch.vals(addr).to_vec()
            } else {
                // `if` without else, `unless`, `X if Y`: a logop.
                // True when the block ran, false when it was skipped.
                let c = st.cond.vals(addr);
                vec![c[1] + c[2], c[3]]
            }
        }
        (What::Cond { .. }, None) => {
            let n = dec.ty.rsplit('_').next().and_then(|n| n.parse().ok()).unwrap_or(3);
            vec![0; n]
        }
        (What::Cond { .. }, Some(op)) => cond_counts(op, st.cond.vals(op.as_ptr() as usize)).1,
    }
}

struct FileEntry {
    /// Name as stored in the database: relative to the start
    /// directory when inside it.
    norm: Vec<u8>,
    abs: PathBuf,
    units: Vec<Unit>,
}

/// What a COP's file name resolves to.
#[derive(Clone, Copy)]
struct Loc {
    file: usize,
    /// Set when the name is an eval's, "(eval N)[file:line]": every
    /// statement of the eval counts for the line the eval is on.
    line: Option<u32>,
}

struct Report<'a> {
    perl: &'a Perl,
    st: &'a State,
    files: Vec<FileEntry>,
    by_name: HashMap<Vec<u8>, Option<Loc>>,
    /// Files taken for now that -ignore / +ignore may yet leave out.
    unjudged: Vec<Vec<u8>>,
    last_ptr: *const c_char,
    last_loc: Option<Loc>,
    seen_root: HashSet<usize>,
}

/// "(eval 12)[lib/Foo.pm:34]" -> ("lib/Foo.pm", 34)
fn eval_origin(name: &[u8]) -> Option<(&[u8], u32)> {
    let rest = name.strip_prefix(b"(eval ")?;
    let digits = rest.iter().take_while(|c| c.is_ascii_digit()).count();
    let rest = rest[digits..].strip_prefix(b")[")?;
    if digits == 0 {
        return None;
    }
    // greedy "(.*):(\d+)\]" — the last ":digits]" in the name
    let mut end = rest.len();
    while let Some(close) = rest[..end].iter().rposition(|&c| c == b']') {
        let num_start = rest[..close].iter().rposition(|c| !c.is_ascii_digit()).map_or(0, |i| i + 1);
        if num_start < close && num_start > 0 && rest[num_start - 1] == b':' {
            let line = std::str::from_utf8(&rest[num_start..close]).ok()?.parse().ok()?;
            return Some((&rest[..num_start - 1], line));
        }
        end = close;
    }
    None
}

/// B::Deparse's `is_scope`.
fn is_scope(op: Op) -> bool {
    match op.opcode() {
        Some(opcode::OP_LEAVE | opcode::OP_SCOPE | opcode::OP_LINESEQ) => true,
        Some(opcode::OP_NULL) => op
            .first()
            .is_some_and(|f| f.opcode() == Some(opcode::OP_ENTER) || is_scope(f)),
        _ => false,
    }
}

/// When `op` is the `elsif` part of an if statement (B::Deparse's
/// `is_ifelse_cont`), the nextstate perl puts in front of its
/// condition to get the line number right. Devel::Cover does not
/// take that one for a statement.
fn elsif_cop(op: Op) -> Option<Op> {
    let logop = op.first()?;
    if !matches!(logop.opcode(), Some(opcode::OP_AND | opcode::OP_COND_EXPR)) {
        return None;
    }
    let cond = logop.first()?;
    if !is_scope(cond.sibling()?) || cond.opcode() != Some(opcode::OP_LINESEQ) {
        return None;
    }
    cond.first()
}

fn contains(hay: &[u8], needle: &[u8]) -> bool {
    hay.windows(needle.len()).any(|w| w == needle)
}

impl<'a> Report<'a> {
    fn new(perl: &'a Perl, st: &'a State) -> Self {
        Report {
            perl,
            st,
            files: Vec::new(),
            by_name: HashMap::new(),
            unjudged: Vec::new(),
            last_ptr: std::ptr::null(),
            last_loc: None,
            seen_root: HashSet::new(),
        }
    }

    /// Devel::Cover's `use_file` + `normalised_file` for its default
    /// options: is this a file to report on, and under which name.
    fn resolve(&mut self, raw: &[u8]) -> Option<Loc> {
        if let Some(loc) = self.by_name.get(raw) {
            return *loc;
        }
        let mut name = raw;
        let mut line = None;
        while let Some((inner, l)) = eval_origin(name) {
            name = inner;
            line = Some(l);
        }
        let loc = self.file_id(name).map(|file| Loc { file, line });
        self.by_name.insert(raw.to_vec(), loc);
        loc
    }

    fn file_id(&mut self, name: &[u8]) -> Option<usize> {
        let name = match name.windows(17).position(|w| w == b" (autosplit into ") {
            Some(i) => &name[..i],
            None => name,
        };
        if name.is_empty() || contains(name, b"(eval ") {
            return None;
        }
        // A relative name is relative to where the program was when
        // it loaded the file; that is not recorded, so try where it
        // started and where it is now.
        let mut path = self.st.dir.join(OsStr::from_bytes(name));
        if fs::symlink_metadata(&path).is_err()
            && let Ok(cwd) = std::env::current_dir()
        {
            path = cwd.join(OsStr::from_bytes(name));
        }
        let meta = fs::symlink_metadata(&path).ok()?;
        // Like Devel::Cover: a symbolic link keeps its own name.
        let abs = if meta.file_type().is_symlink() {
            fs::metadata(&path).ok()?;
            path
        } else {
            fs::canonicalize(&path).ok()?
        };
        let norm: Vec<u8> = match abs.strip_prefix(&self.st.dir) {
            Ok(rel) => rel.as_os_str().as_bytes().to_vec(),
            Err(_) => abs.as_os_str().as_bytes().to_vec(),
        };
        if let Some(i) = self.files.iter().position(|f| f.norm == norm) {
            return Some(i);
        }
        if contains(&norm, b"/Devel/Cover.")
            || contains(&norm, b"/Devel/Cover/")
            || contains(&norm, b"LibPerlRs/Cover.pm")
            || contains(&norm, b"LibPerlRs/Cover/")
        {
            return None;
        }
        if self.st.blib && (norm.starts_with(b"t/") || norm.ends_with(b".t") || norm == b"test.pl")
        {
            return None;
        }
        if self.st.inc.iter().any(|inc| norm.starts_with(inc)) {
            return None;
        }
        if self.st.ignore {
            match self.st.judged.get(&norm) {
                Some(true) => return None,
                Some(false) => {}
                // Taken until Perl has matched the patterns: `run`
                // writes nothing while a file is in doubt.
                None => self.unjudged.push(norm.clone()),
            }
        }
        self.files.push(FileEntry { norm, abs, units: Vec::new() });
        Some(self.files.len() - 1)
    }

    /// File and line of a COP, when it is in a file to report on.
    fn locate(&mut self, cop: Cop) -> Option<(usize, u32)> {
        let ptr = cop.file_ptr();
        let loc = if ptr == self.last_ptr {
            self.last_loc
        } else {
            let loc = match cop.file_cstr() {
                Some(name) => self.resolve(name.to_bytes()),
                None => None,
            };
            self.last_ptr = ptr;
            self.last_loc = loc;
            loc
        }?;
        Some((loc.file, loc.line.unwrap_or_else(|| cop.line())))
    }

    /// The statements of one op tree, in tree order, as Devel::Cover
    /// 1.52 picks them.
    fn statements(&mut self, root: Op) -> Vec<(usize, u32, u64, u64)> {
        let mut found = Vec::new();
        // nextstates in front of elsif conditions
        let mut not_statements: Vec<*mut OP> = Vec::new();
        // Op::walk also goes into the replacement code of s///e.
        for op in root.walk() {
            // A statement the optimiser removed is still listed (B
            // classes an ex-nextstate as a COP). It never runs.
            let removed = op.opcode() == Some(opcode::OP_NULL);
            if let Some(cop) = op.as_cop(self.perl) {
                // A statement nothing follows — the closing brace of
                // a block, say — is not one.
                if op.next().and_then(|n| n.next()).is_some()
                    && !not_statements.contains(&op.as_ptr())
                {
                    if let Some((file, line)) = self.locate(cop) {
                        let addr = op.as_ptr() as usize;
                        let count = if removed { 0 } else { self.st.table.get(addr) };
                        let nanos = if self.st.timed { self.st.time.get(addr) } else { 0 };
                        found.push((file, line, count, nanos));
                    }
                }
            }
            if removed && let Some(cop) = elsif_cop(op) {
                not_statements.push(cop.as_ptr());
            }
        }
        found
    }

    /// The op Devel::Cover's `sub_info` takes as the start of a sub.
    fn sub_start(root: Op) -> Option<Op> {
        let lineseq = root.first()?;
        let Some(mut start) = lineseq.first() else {
            // completely empty sub: sub empty { }
            return (lineseq.opcode() == Some(opcode::OP_NEXTSTATE)).then_some(lineseq);
        };
        // signatures
        if start.opcode() == Some(opcode::OP_NULL)
            && let Some(inner) = start.first()
            && inner.opcode() == Some(opcode::OP_LINESEQ)
            && let Some(cop) = inner.first()
            && cop.opcode() == Some(opcode::OP_NEXTSTATE)
        {
            start = cop;
        }
        Some(start)
    }

    fn sub_name(&self, cv: Cv) -> String {
        let name = match cv.names(self.perl) {
            Some((_, name)) => name,
            None => return "--unknown--".to_string(),
        };
        if name.starts_with("__ANON__[") {
            return "__ANON__".to_string();
        }
        name.replace(['\t', '\n'], " ")
    }

    /// What B::Deparse said about the ops under `root`, with the file
    /// each is reported in.
    fn fresh(&mut self, root: Op) -> Vec<(usize, Dec)> {
        let st = self.st;
        let mut found: Vec<(usize, usize, Dec)> = Vec::new();
        for (idx, op) in root.walk().enumerate() {
            let Some(d) = st.pool.get(&(op.as_ptr() as usize)) else { continue };
            let Some(cop) = Op::from_raw(d.cop as *const OP).and_then(|o| o.as_cop(self.perl)) else {
                continue;
            };
            let Some((file, line)) = self.locate(cop) else { continue };
            let ty = match d.what {
                What::Branch { .. } => String::new(),
                What::Cond { .. } => {
                    let (name, counts) = cond_counts(op, st.cond.vals(op.as_ptr() as usize));
                    format!("{name}_{}", counts.len())
                }
            };
            found.push((
                d.seq,
                file,
                Dec { idx, optype: op.op_type_raw(), line, what: d.what.clone(), ty },
            ));
        }
        found.sort_by_key(|f| f.0);
        found.into_iter().map(|(_, file, dec)| (file, dec)).collect()
    }

    fn add_units(
        &mut self,
        home: Option<(usize, u32, String, Option<u64>)>,
        stmts: Vec<(usize, u32, u64, u64)>,
        cv: Cv,
        root: Op,
        main: bool,
    ) {
        let st = self.st;
        let wants = st.decisions
            && root.walk().any(|op| {
                let t = op.op_type_raw();
                t == COND_EXPR || is_logop(t)
            });
        let code = Code {
            root,
            cv: cv.as_ptr() as usize,
            main,
            wants,
            pod: st.pod && !main && home.as_ref().is_some_and(|h| h.3.is_some()),
            described: st.described.contains(&(root.as_ptr() as usize)),
        };
        let mut fresh = if wants && !st.pool.is_empty() { self.fresh(root) } else { Vec::new() };
        let mut per_file: Vec<(usize, Vec<(u32, u64, u64)>)> = Vec::new();
        for (file, line, count, nanos) in stmts {
            match per_file.iter_mut().find(|(f, _)| *f == file) {
                Some((_, v)) => v.push((line, count, nanos)),
                None => per_file.push((file, vec![(line, count, nanos)])),
            }
        }
        let (home_file, line, name, sub) = match home {
            Some((f, l, n, s)) => (Some(f), l, n, s),
            None => (None, 0, String::new(), None),
        };
        if let Some(f) = home_file
            && !per_file.iter().any(|(pf, _)| *pf == f)
        {
            per_file.push((f, Vec::new())); // a sub without statements is still a sub
        }
        for (file, stmts) in per_file {
            let mine;
            (mine, fresh) = fresh.into_iter().partition(|(f, _)| *f == file);
            let fresh = mine.into_iter().map(|(_, dec)| dec).collect();
            let unit = if Some(file) == home_file {
                let fresh_pod = st.pods.get(&(root.as_ptr() as usize)).copied().filter(|_| code.pod);
                Unit { line, name: name.clone(), sub, stmts, code, fresh, fresh_pod }
            } else {
                // statements that a "#line" directive puts in another file
                let from = home_file.map_or(String::new(), |f| {
                    String::from_utf8_lossy(&self.files[f].norm).into_owned()
                });
                Unit { line, name: format!("{name} <{from}>"), sub: None, stmts, code, fresh, fresh_pod: None }
            };
            self.files[file].units.push(unit);
        }
    }

    /// The CVs to start from, in report order, and through their pads
    /// the anonymous subs written in them.
    ///
    /// Devel::Cover 1.52 lists under the subroutine criterion the
    /// named subs, the phase blocks, and the anonymous subs directly
    /// inside a named sub or the main program; the statements of
    /// deeper ones are reported, the subs themselves are not.
    fn cvs(&mut self, roots: &[(Cv, CvOrigin)]) {
        // The walker leaves a named sub found in a pad, and the
        // prototype of a closure installed under a name, to the name.
        let mut nodes = Vec::new();
        CvWalker::new(self.perl).walk_tree_from(roots, &mut |node| nodes.push(*node));
        // Code is told apart by op tree here, not by CV as the walker
        // does: closures made from one `sub {...}` are separate CVs
        // sharing a tree. Nodes come parents first: while this is
        // set, the nodes deeper than it are inside code seen before.
        let mut skip_below: Option<usize> = None;
        // Origin of the starting point the current nodes belong to.
        let mut origin = CvOrigin::Main;
        for node in nodes {
            if skip_below.is_some_and(|d| node.depth > d) {
                continue;
            }
            skip_below = None;
            if node.depth == 0 {
                origin = node.origin;
            }
            let root = match node.origin {
                CvOrigin::Main => self.perl.main_root(),
                _ => node.cv.root_op(),
            };
            let Some(root) = root else { continue };
            if !self.seen_root.insert(root.as_ptr() as usize) {
                skip_below = Some(node.depth);
                continue;
            }
            if node.origin == CvOrigin::Main {
                let stmts = self.statements(root);
                self.add_units(None, stmts, node.cv, root, true);
                continue;
            }
            let listed = node.depth == 0
                || (node.depth == 1 && matches!(origin, CvOrigin::Main | CvOrigin::Named));
            self.sub(node.cv, root, listed);
        }
    }

    fn sub(&mut self, cv: Cv, root: Op, listed: bool) {
        // A statement the optimiser removed does not count here.
        let start = Self::sub_start(root)
            .filter(|s| s.opcode() != Some(opcode::OP_NULL))
            .and_then(|s| Some((s, s.as_cop(self.perl)?)));
        let Some((start, cop)) = start else {
            // No statement to locate the sub by: report what is
            // inside, without a subroutine entry.
            let stmts = self.statements(root);
            self.add_units(None, stmts, cv, root, false);
            return;
        };
        let Some((file, line)) = self.locate(cop) else { return };
        let name = self.sub_name(cv);
        let sub = listed.then(|| self.st.table.get(start.as_ptr() as usize));
        let stmts = self.statements(root);
        self.add_units(Some((file, line, name, sub)), stmts, cv, root, false);
    }

    /// Returns the code whose branches and conditions have to be
    /// described before the database can be written; none when it
    /// was written.
    ///
    /// Or the files that -ignore / +ignore must be asked about first:
    /// nothing is written then, and no sub is asked to be described.
    fn run(mut self) -> Result<(Vec<Vec<u8>>, Vec<Code>), String> {
        let perl = self.perl;

        // Named subs, in an order that does not depend on hash order.
        let mut named: Vec<(Cv, Op)> = Vec::new();
        StashWalker::new(perl).walk_cvs("main", &mut |cv| {
            if !cv.is_xsub()
                && let Some(root) = cv.root_op()
            {
                named.push((cv, root));
            }
        });
        let in_stash: HashSet<usize> = named.iter().map(|(cv, _)| cv.as_ptr() as usize).collect();
        for &cv in &self.st.kept {
            if !in_stash.contains(&(cv.as_ptr() as usize))
                && let Some(root) = cv.root_op()
            {
                named.push((cv, root));
            }
        }
        let mut keyed: Vec<(Vec<u8>, u32, String, Cv, Op)> = named
            .into_iter()
            .map(|(cv, root)| {
                let (file, line) = match cv.first_cop(perl) {
                    Some(cop) => (
                        cop.file_cstr().map_or(Vec::new(), |f| f.to_bytes().to_vec()),
                        cop.line(),
                    ),
                    None => (Vec::new(), 0),
                };
                (file, line, self.sub_name(cv), cv, root)
            })
            .collect();
        keyed.sort_by(|a, b| (&a.0, a.1, &a.2).cmp(&(&b.0, b.1, &b.2)));

        let mut roots: Vec<(Cv, CvOrigin)> = Vec::new();
        if let Some(main) = perl.main_cv() {
            roots.push((main, CvOrigin::Main));
        }
        let mut phase: Vec<(Cv, Phase)> = Vec::new();
        phase.extend(perl.special_blocks(Phase::Begin).into_iter().map(|cv| (cv, Phase::Begin)));
        phase.extend(perl.special_blocks(Phase::Check).into_iter().map(|cv| (cv, Phase::Check)));
        phase.extend(self.st.inits.iter().map(|&cv| (cv, Phase::Init)));
        phase.extend(self.st.ends.iter().map(|&cv| (cv, Phase::End)));
        // END blocks declared after the INIT phase
        phase.extend(perl.special_blocks(Phase::End).into_iter().map(|cv| (cv, Phase::End)));
        roots.extend(phase.into_iter().map(|(cv, phase)| (cv, CvOrigin::Phase(phase))));
        roots.extend(keyed.into_iter().map(|k| (k.3, CvOrigin::Named)));
        self.cvs(&roots);

        if !self.unjudged.is_empty() {
            return Ok((std::mem::take(&mut self.unjudged), Vec::new()));
        }
        self.write().map(|needs| (Vec::new(), needs))
    }

    fn write(self) -> Result<Vec<Code>, String> {
        let st = self.st;
        let structure_dir = st.db.join("structure");
        fs::create_dir_all(&structure_dir)
            .map_err(|e| format!("can't mkdir {}: {e}", structure_dir.display()))?;

        let mut counts = Vec::new();
        let mut digests = Vec::new();
        let mut vecs = Vec::new();
        let mut needs = Vec::new();
        // Devel::Cover takes a file's digest when it meets its first
        // statement: a file without statements is not reported. For
        // pod coverage it takes the digest for a sub too.
        for file in self.files.iter().filter(|f| f.units.iter().any(|u| !u.stmts.is_empty() || u.code.pod)) {
            let Ok(content) = fs::read(&file.abs) else { continue };
            let digest = out::md5_hex(&content);
            let Some(Counts { statement, subroutine, branch, condition, pod, time }) =
                layout(st, &structure_dir, &digest, file, &mut needs)?
            else {
                continue;
            };

            let mut count = Vec::new();
            let mut vec = Vec::new();
            for (name, c) in [("branch", &branch), ("condition", &condition)] {
                if c.is_empty() {
                    continue;
                }
                count.push((name.as_bytes().to_vec(), V::Arr(c.iter().map(|x| V::ints(x.iter().copied())).collect())));
                let flat: Vec<u64> = c.iter().flatten().copied().collect();
                vec.push((name.as_bytes().to_vec(), bit_vec(&flat)));
            }
            for (name, c) in [("pod", &pod), ("statement", &statement), ("subroutine", &subroutine)] {
                if c.is_empty() {
                    continue;
                }
                count.push((name.as_bytes().to_vec(), V::ints(c.iter().copied())));
                vec.push((name.as_bytes().to_vec(), bit_vec(c)));
            }
            if st.timed {
                // Microseconds; nothing for a statement that took none.
                let micros = time.iter().map(|&n| if n == 0 { V::Null } else { V::Int(n / 1000) });
                count.push((b"time".to_vec(), V::Arr(micros.collect())));
            }
            counts.push((file.norm.clone(), V::Map(count)));
            vecs.push((file.norm.clone(), V::Map(vec)));
            digests.push((file.norm.clone(), V::str(&digest)));
        }

        if !needs.is_empty() {
            return Ok(needs);
        }

        let mut collected = vec![V::str("statement"), V::str("subroutine")];
        if st.pod {
            collected.insert(0, V::str("pod"));
        }
        if st.decisions {
            collected.splice(0..0, [V::str("branch"), V::str("condition")]);
        }
        if st.timed {
            collected.push(V::str("time"));
        }
        let finish = now();
        let nanos = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.subsec_nanos());
        let id = format!("{}.{}.{:05}", finish as u64, std::process::id(), nanos % 65536);
        let body = map([
            ("OS", V::str(&st.os)),
            ("collected", V::Arr(collected)),
            ("count", V::Map(counts)),
            ("digests", V::Map(digests)),
            ("dir", V::str(st.dir.as_os_str().as_bytes())),
            ("finish", V::Float(finish)),
            ("name", V::Null),
            ("perl", V::str(&st.perl_version)),
            ("run", V::str(&st.script)),
            ("start", V::Float(st.start)),
            ("vec", V::Map(vecs)),
            ("version", V::Null),
        ]);
        let db = map([("runs", V::Map(vec![(id.as_bytes().to_vec(), body)]))]);
        let run_dir = st.db.join("runs").join(&id);
        fs::create_dir_all(&run_dir).map_err(|e| format!("can't mkdir {}: {e}", run_dir.display()))?;
        let path = run_dir.join(DB_FILE);
        fs::write(&path, encode(st.format, &db)).map_err(|e| format!("can't write {}: {e}", path.display()))?;
        Ok(needs)
    }
}

/// Devel::Cover's `vec` of a criterion: one bit per count.
fn bit_vec(c: &[u64]) -> V {
    let mut bits = vec![0u8; c.len().div_ceil(8)];
    for (i, &n) in c.iter().enumerate() {
        if n > 0 {
            bits[i / 8] |= 1 << (i % 8);
        }
    }
    map([("size", V::Int(c.len() as u64)), ("vec", V::Str(bits))])
}

fn encode(format: Format, v: &V) -> Vec<u8> {
    let mut out = Vec::new();
    match format {
        Format::Json => out::json(v, &mut out),
        Format::Sereal => out::sereal(v, &mut out),
    }
    out
}

// ---------------------------------------------------------------
// The structure of a file: which statement and which sub sits at
// which index of the count arrays.
//
// A count array has no keys, only positions, so every process that
// reports on a file has to agree on them. Devel::Cover reads all the
// structure files back at the end of each process to do that. Here
// the agreement is kept in a small text file next to each structure
// file ("<digest>.units": Devel::Cover skips names with a dot), which
// lists the units — subs — seen so far with the lines of their
// statements. A process finds its units there, appends the ones that
// are new, and rewrites the structure file only in that case.

struct StoredUnit {
    line: u32,
    name: String,
    listed: bool,
    lines: Vec<u32>,
    decs: Vec<Dec>,
    /// Listed under the pod criterion, as documented or as not.
    pod: Option<bool>,
}

/// First line of a units file. A database holds either units with
/// their branches and conditions (and likewise their pod entries) or
/// units without: a unit listed without them could not get them
/// later, the positions after it being taken.
fn units_header(st: &State) -> String {
    let mut mode = Vec::new();
    if st.decisions {
        mode.push("branch,condition".to_string());
    }
    if st.pod {
        mode.push(["pod", st.pod_options.as_str()].join("-").trim_end_matches('-').to_string());
    }
    if mode.is_empty() {
        mode.push("statement".to_string());
    }
    format!("LibPerlRs::Cover units 2 {}", mode.join(","))
}

fn parse_units(text: &str) -> Vec<StoredUnit> {
    let mut units: Vec<StoredUnit> = Vec::new();
    for l in text.lines() {
        let f: Vec<&str> = l.split('\t').collect();
        let num = |i: usize| f.get(i).and_then(|s| s.parse::<u32>().ok());
        match (f[0], f.len()) {
            ("u", n) if n >= 5 => units.push(StoredUnit {
                line: num(1).unwrap_or(0),
                listed: f[2] == "1",
                lines: f[3].split(',').filter_map(|n| n.parse().ok()).collect(),
                // The name is the rest of the line.
                name: f[4..].join("\t"),
                decs: Vec::new(),
                pod: None,
            }),
            ("p", 2) => {
                if let Some(unit) = units.last_mut() {
                    unit.pod = Some(f[1] == "1");
                }
            }
            ("b", 5) | ("c", 8) => {
                let (Some(unit), Some(idx), Some(optype), Some(line)) =
                    (units.last_mut(), num(1), num(2), num(3))
                else {
                    continue;
                };
                let (what, ty) = if f[0] == "b" {
                    (What::Branch { text: f[4].to_string() }, String::new())
                } else {
                    (
                        What::Cond { op: f[5].to_string(), left: f[6].to_string(), right: f[7].to_string() },
                        f[4].to_string(),
                    )
                };
                unit.decs.push(Dec { idx: idx as usize, optype, line, what, ty });
            }
            _ => {}
        }
    }
    units
}

fn units_text(units: &[StoredUnit], st: &State) -> String {
    let mut text = units_header(st) + "\n";
    for u in units {
        let lines: Vec<String> = u.lines.iter().map(|l| l.to_string()).collect();
        text.push_str(&format!("u\t{}\t{}\t{}\t{}\n", u.line, u.listed as u8, lines.join(","), u.name));
        if let Some(p) = u.pod {
            text.push_str(&format!("p\t{}\n", p as u8));
        }
        for d in &u.decs {
            match &d.what {
                What::Branch { text: t } => {
                    text.push_str(&format!("b\t{}\t{}\t{}\t{}\n", d.idx, d.optype, d.line, t))
                }
                What::Cond { op, left, right } => text.push_str(&format!(
                    "c\t{}\t{}\t{}\t{}\t{}\t{}\t{}\n",
                    d.idx, d.optype, d.line, d.ty, op, left, right
                )),
            }
        }
    }
    text
}

/// The count arrays of one file, one entry per entry of its structure.
struct Counts {
    statement: Vec<u64>,
    subroutine: Vec<u64>,
    branch: Vec<Vec<u64>>,
    condition: Vec<Vec<u64>>,
    /// 1 for a documented sub, 0 for one that is not.
    pod: Vec<u64>,
    /// Nanoseconds, by statement.
    time: Vec<u64>,
}

/// Place the units of `file` and return its count arrays.
///
/// Returns None, with the code in question added to `needs`, when a
/// unit is new to the database and its branches and conditions have
/// not been described: nothing is written then.
fn layout(
    st: &State,
    structure_dir: &Path,
    digest: &str,
    file: &FileEntry,
    needs: &mut Vec<Code>,
) -> Result<Option<Counts>, String> {
    let side_path = structure_dir.join(format!("{digest}.units"));
    let err = |e: std::io::Error| format!("{}: {e}", side_path.display());
    let mut side =
        fs::OpenOptions::new().read(true).write(true).create(true).truncate(false).open(&side_path).map_err(err)?;
    side.lock().map_err(err)?;
    let mut text = String::new();
    side.read_to_string(&mut text).map_err(err)?;
    if !text.is_empty() && text.lines().next() != Some(units_header(st).as_str()) {
        return Err(format!(
            "{} was written with other -coverage criteria, or by another version of LibPerlRs::Cover: \
             delete the coverage database",
            side_path.display()
        ));
    }
    let mut stored = parse_units(&text);
    let known = stored.len();

    // Where each stored unit starts.
    let mut by_key: HashMap<(u32, &str), Vec<usize>> = HashMap::new();
    for (i, u) in stored.iter().enumerate() {
        by_key.entry((u.line, u.name.as_str())).or_default().push(i);
    }
    let mut claimed = vec![false; known];
    let mut placed: Vec<usize> = Vec::with_capacity(file.units.len());
    let mut added: Vec<StoredUnit> = Vec::new();
    let mut undescribed = false;
    for unit in &file.units {
        let same = |s: &StoredUnit| {
            s.listed == unit.sub.is_some()
                && s.lines.len() == unit.stmts.len()
                && s.lines.iter().zip(&unit.stmts).all(|(a, b)| *a == b.0)
        };
        let hit = by_key
            .get(&(unit.line, unit.name.as_str()))
            .and_then(|c| c.iter().copied().find(|&i| !claimed[i] && same(&stored[i])));
        match hit {
            Some(i) => {
                claimed[i] = true;
                placed.push(i);
            }
            None => {
                if (unit.code.wants || unit.code.pod) && !unit.code.described {
                    needs.push(unit.code);
                    undescribed = true;
                }
                placed.push(known + added.len());
                added.push(StoredUnit {
                    line: unit.line,
                    name: unit.name.clone(),
                    listed: unit.sub.is_some(),
                    lines: unit.stmts.iter().map(|s| s.0).collect(),
                    decs: unit.fresh.clone(),
                    pod: unit.fresh_pod,
                });
            }
        }
    }
    drop(by_key);
    if undescribed {
        return Ok(None);
    }
    let changed = !added.is_empty();
    stored.extend(added);

    let is_branch = |d: &Dec| matches!(d.what, What::Branch { .. });
    let mut stmt_start = Vec::with_capacity(stored.len());
    let mut sub_index = Vec::with_capacity(stored.len());
    let mut branch_start = Vec::with_capacity(stored.len());
    let mut cond_start = Vec::with_capacity(stored.len());
    let mut pod_index = Vec::with_capacity(stored.len());
    let mut n_pod = 0usize;
    let (mut n_stmt, mut n_sub) = (0usize, 0usize);
    let mut branch: Vec<Vec<u64>> = Vec::new();
    let mut condition: Vec<Vec<u64>> = Vec::new();
    for u in &stored {
        stmt_start.push(n_stmt);
        sub_index.push(n_sub);
        branch_start.push(branch.len());
        cond_start.push(condition.len());
        pod_index.push(n_pod);
        n_pod += u.pod.is_some() as usize;
        n_stmt += u.lines.len();
        n_sub += u.listed as usize;
        for d in &u.decs {
            let zero = dec_counts(st, d, None);
            if is_branch(d) { branch.push(zero) } else { condition.push(zero) }
        }
    }

    let mut statement = vec![0u64; n_stmt];
    let mut time = vec![0u64; n_stmt];
    let mut subroutine = vec![0u64; n_sub];
    let mut pod = vec![0u64; n_pod];
    for (unit, &i) in file.units.iter().zip(&placed) {
        for (k, s) in unit.stmts.iter().enumerate() {
            statement[stmt_start[i] + k] += s.1;
            time[stmt_start[i] + k] += s.2;
        }
        if let Some(calls) = unit.sub {
            subroutine[sub_index[i]] += calls;
        }
        if let Some(documented) = stored[i].pod {
            pod[pod_index[i]] += documented as u64;
        }
        let decs = &stored[i].decs;
        if decs.is_empty() {
            continue;
        }
        let ops: Vec<Op> = unit.code.root.walk().collect();
        let (mut b, mut c) = (branch_start[i], cond_start[i]);
        for d in decs {
            let op = ops.get(d.idx).copied().filter(|op| op.op_type_raw() == d.optype);
            let slot = if is_branch(d) {
                b += 1;
                &mut branch[b - 1]
            } else {
                c += 1;
                &mut condition[c - 1]
            };
            if op.is_none() {
                continue;
            }
            // Devel::Cover counts a condition run in void context as
            // one with two outcomes: the length can differ by run.
            let counts = dec_counts(st, d, op);
            if slot.iter().all(|&n| n == 0) && slot.len() != counts.len() {
                *slot = counts;
            } else {
                for (k, n) in counts.into_iter().enumerate() {
                    if k < slot.len() {
                        slot[k] += n;
                    }
                }
            }
        }
    }

    if changed {
        // The structure file first: a process that finds the units
        // listed must find the structure too.
        let mut totals = vec![("statement", V::Int(n_stmt as u64)), ("subroutine", V::Int(n_sub as u64))];
        if !branch.is_empty() {
            totals.push(("branch", V::Int(branch.len() as u64)));
        }
        if !condition.is_empty() {
            totals.push(("condition", V::Int(condition.len() as u64)));
        }
        if n_pod > 0 {
            totals.push(("pod", V::Int(n_pod as u64)));
        }
        let totals = V::Map(totals.into_iter().map(|(k, v)| (k.as_bytes().to_vec(), v)).collect());
        let starts = vec![(b"-1".to_vec(), map([("__COVER__", V::Arr(vec![totals]))]))];
        let mut entries = vec![
            ("digest", V::str(digest)),
            ("file", V::Str(file.norm.clone())),
            ("start", V::Map(starts)),
        ];
        if n_stmt > 0 {
            entries.push((
                "statement",
                V::ints(stored.iter().flat_map(|u| u.lines.iter().map(|&l| l as u64))),
            ));
        }
        if n_sub > 0 {
            entries.push((
                "subroutine",
                V::Arr(
                    stored
                        .iter()
                        .filter(|u| u.listed)
                        .map(|u| V::Arr(vec![V::Int(u.line as u64), V::str(&u.name)]))
                        .collect(),
                ),
            ));
        }
        if n_pod > 0 {
            entries.push((
                "pod",
                V::Arr(
                    stored
                        .iter()
                        .filter(|u| u.pod.is_some())
                        .map(|u| V::Arr(vec![V::Int(u.line as u64), V::str(&u.name)]))
                        .collect(),
                ),
            ));
        }
        let (mut branches, mut conditions) = (Vec::new(), Vec::new());
        for d in stored.iter().flat_map(|u| &u.decs) {
            match &d.what {
                What::Branch { text } => branches
                    .push(V::Arr(vec![V::Int(d.line as u64), map([("text", V::str(unescape(text)))])])),
                What::Cond { op, left, right } => conditions.push(V::Arr(vec![
                    V::Int(d.line as u64),
                    map([
                        ("left", V::str(unescape(left))),
                        ("op", V::str(unescape(op))),
                        ("right", V::str(unescape(right))),
                        ("type", V::str(&d.ty)),
                    ]),
                ])),
            }
        }
        if !branches.is_empty() {
            entries.push(("branch", V::Arr(branches)));
        }
        if !conditions.is_empty() {
            entries.push(("condition", V::Arr(conditions)));
        }
        let structure = V::Map(entries.into_iter().map(|(k, v)| (k.as_bytes().to_vec(), v)).collect());
        let tmp = structure_dir.join(format!(".{digest}.{}", std::process::id()));
        let dst = structure_dir.join(digest);
        fs::write(&tmp, encode(st.format, &structure)).map_err(|e| format!("{}: {e}", tmp.display()))?;
        fs::rename(&tmp, &dst).map_err(|e| format!("{}: {e}", dst.display()))?;

        side.set_len(0).map_err(err)?;
        side.seek(SeekFrom::Start(0)).map_err(err)?;
        side.write_all(units_text(&stored, st).as_bytes()).map_err(err)?;
    }
    Ok(Some(Counts { statement, subroutine, branch, condition, pod, time }))
}

xs_boot! {
    package = "LibPerlRs::Cover";
    subs = [_start, _snapshot, _judged, _report, _pause];
}
