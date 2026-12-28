//! Compare and synchronize folders.
//!
//! [`compare`] walks two folders side by side, a folder at a time, pairs
//! the names (exactly, else ignoring case when asked; Unicode forms are
//! one name either way), and reports a row per file: on one side only,
//! newer on one side, equal, or different. Rows come as they are found,
//! so a big tree shows up while it is walked and memory holds one folder
//! at a time. [`run_sync`] carries out the actions the user chose, as an
//! operation: copies both ways (attributes kept, copies verified when
//! asked), then deletions to the trash, each checked against what the
//! comparison saw. [`compare_pairs`] compares files byte for byte for the
//! panels' Compare Folders.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use ferryx_core::collation::natural_cmp;
use ferryx_vfs::error::{VfsError, VfsErrorKind};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use unicode_normalization::UnicodeNormalization;

use crate::checksum::name_filter;
use crate::copy;
use crate::identity::FileIdentity;
use crate::journal::Change;
use crate::runner::OpContext;
use crate::types::*;

/// What a comparison reads of each file at a time: long runs, so two
/// files on one spinning disk are not read a seek at a time.
const COMPARE_BUFFER: usize = 1024 * 1024;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CompareRequest {
    pub left: PathBuf,
    pub right: PathBuf,
    /// Into subfolders; else the top level only, where a folder on one
    /// side is a row of its own and folders on both are left alone.
    pub recursive: bool,
    /// Files of one size are compared byte for byte; equal contents are
    /// equal whatever their times.
    pub compare_content: bool,
    /// Times this close count as the same (FAT keeps two seconds).
    pub time_tolerance_ms: u64,
    /// Files whose names match (`*.jpg;*.png`); empty for all. Folders are
    /// always walked.
    pub name_mask: String,
    pub include_hidden: bool,
    /// Names that differ in case only are different names.
    pub case_sensitive: bool,
}

/// One side of a row, as the comparison saw it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SideInfo {
    pub size: u64,
    pub modified_ms: Option<i64>,
    pub is_dir: bool,
    pub is_symlink: bool,
    /// Carries the identity of a compared folder through the delayed plan.
    pub directory_identity: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum RowState {
    LeftOnly,
    RightOnly,
    LeftNewer,
    RightNewer,
    Equal,
    /// The same time, other sizes or contents: neither is newer.
    Different,
    /// A file on one side, a folder (or a link) on the other.
    Conflict,
}

/// One compared item.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CompareRow {
    /// The item's path under the left folder, with `/`; for an item on
    /// the right only, where it would go there.
    pub left_rel: String,
    /// The same under the right folder (it differs when names matched
    /// ignoring case).
    pub right_rel: String,
    pub is_dir: bool,
    pub left: Option<SideInfo>,
    pub right: Option<SideInfo>,
    pub state: RowState,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct CompareProgress {
    pub folders: u64,
    pub files: u64,
    pub bytes_compared: u64,
    /// The folder being read, relative to the left one.
    pub current: Option<String>,
}

/// One item of a folder.
struct Item {
    name: String,
    side: SideInfo,
}

/// Walks both folders and reports every row; answers how many rows there
/// were, or why the walk could not start.
pub fn compare(
    request: &CompareRequest,
    cancel: &AtomicBool,
    every: Duration,
    on_row: &mut dyn FnMut(CompareRow),
    on_progress: &mut dyn FnMut(&CompareProgress),
    on_error: &mut dyn FnMut(String, String),
) -> Result<u64, String> {
    for root in [&request.left, &request.right] {
        if !root.is_dir() {
            return Err(format!("{} is not a folder", root.display()));
        }
    }
    let mut walk = TreeWalk {
        request,
        filter: name_filter(&request.name_mask)?,
        cancel,
        every,
        last: Instant::now(),
        progress: CompareProgress::default(),
        rows: 0,
        buffers: (vec![0u8; COMPARE_BUFFER], vec![0u8; COMPARE_BUFFER]),
        on_row,
        on_progress,
        on_error,
    };
    walk.folder(Some(request.left.as_path()), Some(request.right.as_path()), "", "");
    walk.progress.current = None;
    (walk.on_progress)(&walk.progress);
    Ok(walk.rows)
}

struct TreeWalk<'a> {
    request: &'a CompareRequest,
    filter: Option<ferryx_core::mask::NameFilter>,
    cancel: &'a AtomicBool,
    every: Duration,
    last: Instant,
    progress: CompareProgress,
    rows: u64,
    buffers: (Vec<u8>, Vec<u8>),
    on_row: &'a mut dyn FnMut(CompareRow),
    on_progress: &'a mut dyn FnMut(&CompareProgress),
    on_error: &'a mut dyn FnMut(String, String),
}

fn join_rel(parent: &str, name: &str) -> String {
    if parent.is_empty() {
        name.to_string()
    } else {
        format!("{parent}/{name}")
    }
}

impl TreeWalk<'_> {
    fn cancelled(&self) -> bool {
        self.cancel.load(Ordering::Relaxed)
    }

    fn report(&mut self, force: bool) {
        if force || self.last.elapsed() >= self.every {
            (self.on_progress)(&self.progress);
            self.last = Instant::now();
        }
    }

    fn emit(&mut self, row: CompareRow) {
        self.rows += 1;
        (self.on_row)(row);
    }

    /// A missing side is empty. An incomplete listing cannot establish
    /// absence for *any* name on the other side of the pair.
    fn read(&mut self, dir: Option<&Path>) -> Option<(Vec<Item>, bool)> {
        let Some(dir) = dir else { return Some((Vec::new(), true)) };
        let read = fs::read_dir(dir).map_err(|e| self.read_error(dir, &e)).ok()?;
        let mut items = Vec::new();
        let mut empty = true;
        for entry in read {
            if self.cancelled() {
                return None;
            }
            // Hidden and filtered files also make a folder nonempty.
            empty = false;
            let entry = entry.map_err(|e| self.read_error(dir, &e)).ok()?;
            let Ok(name) = entry.file_name().into_string() else {
                (self.on_error)(entry.path().display().to_string(), "the name is not valid Unicode".into());
                return None;
            };
            if !self.request.include_hidden && name.starts_with('.') {
                continue;
            }
            let path = entry.path();
            let meta = path.symlink_metadata().map_err(|e| self.read_error(&path, &e)).ok()?;
            if !meta.is_dir() && self.filter.as_ref().is_some_and(|filter| !filter.matches(&name)) {
                continue;
            }
            items.push(Item { name, side: side_of(&path, &meta) });
        }
        Some((items, empty))
    }

    fn read_error(&mut self, path: &Path, e: &std::io::Error) {
        (self.on_error)(path.to_string_lossy().into_owned(), VfsError::io(e, path).message);
    }

    /// Compares a folder pair. Only a confirmed empty folder can have a
    /// recursive row of its own, so an unreadable branch answers false.
    fn folder(&mut self, left: Option<&Path>, right: Option<&Path>, left_rel: &str, right_rel: &str) -> bool {
        if self.cancelled() {
            return false;
        }
        self.progress.folders += 1;
        self.progress.current = Some(if left.is_some() { left_rel } else { right_rel }.to_string());
        self.report(false);
        let Some((left_items, left_empty)) = self.read(left) else { return false };
        let Some((right_items, right_empty)) = self.read(right) else { return false };
        let pairs = pair(left_items, right_items, self.request.case_sensitive);
        let mut folders = Vec::new();
        for (l, r) in pairs {
            if self.cancelled() {
                return false;
            }
            let name_l = l.as_ref().or(r.as_ref()).map(|i| i.name.as_str()).unwrap_or_default();
            let name_r = r.as_ref().or(l.as_ref()).map(|i| i.name.as_str()).unwrap_or_default();
            let rel_l = join_rel(left_rel, name_l);
            let rel_r = join_rel(right_rel, name_r);
            let (ls, rs) = (l.map(|i| i.side), r.map(|i| i.side));
            let left_dir = ls.as_ref().is_some_and(|s| s.is_dir);
            let right_dir = rs.as_ref().is_some_and(|s| s.is_dir);
            let one_dir = (left_dir && rs.is_none()) || (right_dir && ls.is_none());
            if (left_dir && right_dir) || (one_dir && self.request.recursive) {
                if self.request.recursive {
                    folders.push((ls, rs, rel_l, rel_r));
                }
                continue;
            }
            self.progress.files += 1;
            let state = match (&ls, &rs) {
                (Some(_), None) => RowState::LeftOnly,
                (None, Some(_)) => RowState::RightOnly,
                (Some(a), Some(b)) => {
                    let Some(state) = self.decide(&rel_l, &rel_r, a, b) else { continue };
                    state
                }
                (None, None) => continue,
            };
            let is_dir = ls.as_ref().or(rs.as_ref()).is_some_and(|s| s.is_dir);
            self.emit(CompareRow { left_rel: rel_l, right_rel: rel_r, is_dir, left: ls, right: rs, state });
            self.report(false);
        }
        for (ls, rs, rel_l, rel_r) in folders {
            if self.cancelled() {
                return false;
            }
            let (on_left, on_right) = (ls.is_some(), rs.is_some());
            let left_dir = on_left.then(|| self.request.left.join(&rel_l));
            let right_dir = on_right.then(|| self.request.right.join(&rel_r));
            let empty = self.folder(left_dir.as_deref(), right_dir.as_deref(), &rel_l, &rel_r);
            if empty && on_left != on_right && !self.cancelled() {
                self.emit(CompareRow {
                    left_rel: rel_l,
                    right_rel: rel_r,
                    is_dir: true,
                    left: ls,
                    right: rs,
                    state: if on_left { RowState::LeftOnly } else { RowState::RightOnly },
                });
            }
        }
        left_empty && right_empty
    }

    fn decide(&mut self, rel_l: &str, rel_r: &str, a: &SideInfo, b: &SideInfo) -> Option<RowState> {
        if a.is_dir != b.is_dir || a.is_symlink != b.is_symlink {
            return Some(RowState::Conflict);
        }
        let tolerance = self.request.time_tolerance_ms as i64;
        let newer = match (a.modified_ms, b.modified_ms) {
            (Some(x), Some(y)) if (x - y).abs() > tolerance => Some(x > y),
            _ => None,
        };
        let by_time = |different: bool| match newer {
            Some(true) => RowState::LeftNewer,
            Some(false) => RowState::RightNewer,
            None if different => RowState::Different,
            None => RowState::Equal,
        };
        if self.request.compare_content && a.size == b.size {
            let left = self.request.left.join(rel_l);
            let right = self.request.right.join(rel_r);
            let equal = self.same_contents(&left, &right, a.is_symlink)?;
            Some(if equal { RowState::Equal } else { by_time(true) })
        } else {
            Some(by_time(a.size != b.size))
        }
    }

    /// No action can be inferred when a comparison fails or is cancelled.
    fn same_contents(&mut self, a: &Path, b: &Path, links: bool) -> Option<bool> {
        if links {
            let left = fs::read_link(a).map_err(|e| self.read_error(a, &e)).ok()?;
            let right = fs::read_link(b).map_err(|e| self.read_error(b, &e)).ok()?;
            return Some(left == right);
        }
        let cancel = self.cancel;
        let (ba, bb) = (&mut self.buffers.0, &mut self.buffers.1);
        let mut counted = 0u64;
        let result = contents_equal(a, b, ba, bb, cancel, &mut |n| counted += n);
        self.progress.bytes_compared += counted;
        match result {
            Ok(equal) => equal,
            Err(e) => {
                (self.on_error)(e.path.unwrap_or_default(), e.message);
                None
            }
        }
    }
}

pub fn comparison_key(name: &str, case_sensitive: bool) -> String {
    let key = if name.is_ascii() { name.to_owned() } else { name.nfc().collect::<String>() };
    if case_sensitive {
        key
    } else {
        key.to_lowercase()
    }
}

/// The two sides' items paired by name: exactly first, then (unless
/// `case_sensitive`) ignoring case; Unicode composed and decomposed forms
/// are one name. In natural name order.
fn pair(left: Vec<Item>, right: Vec<Item>, case_sensitive: bool) -> Vec<(Option<Item>, Option<Item>)> {
    let mut right_slots: Vec<Option<Item>> = right.into_iter().map(Some).collect();
    let exact: HashMap<String, usize> =
        right_slots.iter().flatten().enumerate().map(|(i, item)| (item.name.clone(), i)).collect();
    let mut out = Vec::new();
    let mut unmatched = Vec::new();
    for item in left {
        match exact.get(&item.name).and_then(|&i| right_slots[i].take()) {
            Some(other) => out.push((Some(item), Some(other))),
            None => unmatched.push(item),
        }
    }
    if !unmatched.is_empty()
        && (!case_sensitive
            || unmatched.iter().any(|item| !item.name.is_ascii())
            || right_slots.iter().flatten().any(|item| !item.name.is_ascii()))
    {
        // Never guess a target if distinct on-disk names share a key.
        let mut slots = HashMap::new();
        for (i, item) in right_slots.iter().enumerate() {
            if let Some(item) = item {
                slots
                    .entry(comparison_key(&item.name, case_sensitive))
                    .and_modify(|s| *s = None)
                    .or_insert(Some(i));
            }
        }
        let mut seen = HashSet::new();
        for item in &unmatched {
            let key = comparison_key(&item.name, case_sensitive);
            if slots.contains_key(&key) && !seen.insert(key.clone()) {
                slots.remove(&key);
            }
        }
        for item in std::mem::take(&mut unmatched) {
            match slots.remove(&comparison_key(&item.name, case_sensitive)) {
                Some(Some(i)) => out.push((Some(item), right_slots[i].take())),
                _ => unmatched.push(item),
            }
        }
    }
    out.extend(unmatched.into_iter().map(|item| (Some(item), None)));
    out.extend(right_slots.into_iter().flatten().map(|item| (None, Some(item))));
    fn name(pair: &(Option<Item>, Option<Item>)) -> &str {
        pair.0.as_ref().or(pair.1.as_ref()).map_or("", |i| i.name.as_str())
    }
    out.sort_by(|a, b| natural_cmp(name(a), name(b)));
    out
}

/// Whether the files at `a` and `b` hold the same bytes, read side by
/// side until they differ; `Ok(None)` when cancelled.
pub fn contents_equal(
    a: &Path,
    b: &Path,
    ba: &mut [u8],
    bb: &mut [u8],
    cancel: &AtomicBool,
    on_bytes: &mut dyn FnMut(u64),
) -> Result<Option<bool>, VfsError> {
    contents_equal_from(a, b, 0, ba, bb, cancel, on_bytes)
}

/// As [`contents_equal`], from `offset` on: the bytes before are known to
/// agree.
pub(crate) fn contents_equal_from(
    a: &Path,
    b: &Path,
    offset: u64,
    ba: &mut [u8],
    bb: &mut [u8],
    cancel: &AtomicBool,
    on_bytes: &mut dyn FnMut(u64),
) -> Result<Option<bool>, VfsError> {
    let mut fa = File::open(a).map_err(|e| VfsError::io(&e, a))?;
    let mut fb = File::open(b).map_err(|e| VfsError::io(&e, b))?;
    if fa.metadata().map(|m| m.len()).ok() != fb.metadata().map(|m| m.len()).ok() {
        return Ok(Some(false));
    }
    if offset > 0 {
        fa.seek(SeekFrom::Start(offset)).map_err(|e| VfsError::io(&e, a))?;
        fb.seek(SeekFrom::Start(offset)).map_err(|e| VfsError::io(&e, b))?;
    }
    loop {
        if cancel.load(Ordering::Relaxed) {
            return Ok(None);
        }
        let na = read_full(&mut fa, ba).map_err(|e| VfsError::io(&e, a))?;
        let nb = read_full(&mut fb, bb).map_err(|e| VfsError::io(&e, b))?;
        on_bytes(na as u64);
        if na != nb || ba[..na] != bb[..nb] {
            return Ok(Some(false));
        }
        if na == 0 {
            return Ok(Some(true));
        }
    }
}

fn read_full(file: &mut File, buffer: &mut [u8]) -> std::io::Result<usize> {
    let mut total = 0;
    while total < buffer.len() {
        match file.read(&mut buffer[total..]) {
            Ok(0) => break,
            Ok(n) => total += n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(e),
        }
    }
    Ok(total)
}

// ─── Synchronizing ───

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum SyncAction {
    CopyToRight,
    CopyToLeft,
    DeleteLeft,
    DeleteRight,
}

/// One item to synchronize, with both sides as the comparison saw them:
/// what changed since is asked about, not overwritten.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SyncItem {
    pub left_rel: String,
    pub right_rel: String,
    pub is_dir: bool,
    pub action: SyncAction,
    pub left: Option<SideInfo>,
    pub right: Option<SideInfo>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SyncPlan {
    pub left: PathBuf,
    pub right: PathBuf,
    /// The comparison went into subfolders: a folder row stands for the
    /// folder alone, not its contents.
    pub recursive: bool,
    pub items: Vec<SyncItem>,
    pub preserve_attributes: bool,
    pub verify: bool,
}

/// The paths of an item: (source, target, what the source was, what the
/// target was).
fn ends<'a>(
    plan: &SyncPlan,
    item: &'a SyncItem,
) -> (PathBuf, PathBuf, Option<&'a SideInfo>, Option<&'a SideInfo>) {
    let left = plan.left.join(&item.left_rel);
    let right = plan.right.join(&item.right_rel);
    match item.action {
        SyncAction::CopyToRight | SyncAction::DeleteLeft => {
            (left, right, item.left.as_ref(), item.right.as_ref())
        }
        SyncAction::CopyToLeft | SyncAction::DeleteRight => {
            (right, left, item.right.as_ref(), item.left.as_ref())
        }
    }
}

fn directory_id(_path: &Path, meta: &fs::Metadata) -> Option<FileIdentity> {
    if !meta.is_dir() {
        return None;
    }
    #[cfg(unix)]
    return Some(FileIdentity::from_metadata(meta));
    #[cfg(not(unix))]
    FileIdentity::of(_path).ok()
}

fn side_of(path: &Path, meta: &fs::Metadata) -> SideInfo {
    SideInfo {
        size: if meta.is_dir() { 0 } else { meta.len() },
        modified_ms: meta.modified().ok().and_then(ferryx_vfs::native::system_time_ms),
        is_dir: meta.is_dir(),
        is_symlink: meta.file_type().is_symlink(),
        directory_identity: directory_id(path, meta).map(FileIdentity::token),
    }
}

/// Matching timestamps alone cannot identify a replaced folder.
fn unchanged(seen: Option<&SideInfo>, now: &SideInfo) -> bool {
    seen == Some(now) && (!now.is_dir || now.directory_identity.is_some())
}

fn changed_error(path: &Path) -> VfsError {
    VfsError::new(VfsErrorKind::Io, Some(path), format!("{} changed after the comparison", path.display()))
}

fn conflict_side(path: &Path, side: Option<&SideInfo>) -> ConflictSide {
    ConflictSide {
        path: path.to_string_lossy().into_owned(),
        size: side.filter(|s| !s.is_dir).map(|s| s.size),
        modified_ms: side.and_then(|s| s.modified_ms),
        is_dir: side.is_some_and(|s| s.is_dir),
    }
}

/// Carries out `plan`: the copies (either way), then the deletions, which
/// go to the trash.
pub fn run_sync(ctx: &OpContext, plan: &SyncPlan) -> Result<(), Abort> {
    let bytes = plan
        .items
        .iter()
        .filter_map(|item| match item.action {
            SyncAction::CopyToRight => item.left.as_ref(),
            SyncAction::CopyToLeft => item.right.as_ref(),
            SyncAction::DeleteLeft | SyncAction::DeleteRight => None,
        })
        .filter(|side| !side.is_dir)
        .map(|side| side.size)
        .sum();
    ctx.set_totals(bytes, plan.items.len() as u64);
    let options = OpOptions {
        preserve_attributes: plan.preserve_attributes,
        verify: plan.verify,
        ..Default::default()
    };
    let mut deletions = Vec::new();
    for item in &plan.items {
        ctx.check()?;
        match item.action {
            SyncAction::CopyToRight | SyncAction::CopyToLeft => copy_one(ctx, plan, item, &options)?,
            SyncAction::DeleteLeft | SyncAction::DeleteRight => deletions.push(item),
        }
    }
    delete_all(ctx, plan, &deletions)
}

fn copy_one(ctx: &OpContext, plan: &SyncPlan, item: &SyncItem, options: &OpOptions) -> Result<(), Abort> {
    let (source, target, seen_source, seen_target) = ends(plan, item);
    ctx.set_current(&source);
    loop {
        ctx.check()?;
        copy::check_destination(ctx, &source, &target)?;
        let source_meta = match source.symlink_metadata() {
            Ok(meta) if unchanged(seen_source, &side_of(&source, &meta)) => meta,
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => {
                if ctx.ask_error(&source, &VfsError::io(&e, &source))? {
                    continue;
                }
                break;
            }
            _ => {
                ctx.ask_skip(&source, &changed_error(&source))?;
                break;
            }
        };
        let target_meta = match target.symlink_metadata() {
            Ok(meta) => Some(meta),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
            Err(e) => {
                if ctx.ask_error(&target, &VfsError::io(&e, &target))? {
                    continue;
                }
                break;
            }
        };
        if let Some(meta) = target_meta {
            let now = side_of(&target, &meta);
            let existing = copy::ExistingTarget::new(&target, meta);
            // A changed or newly appeared target needs fresh approval.
            if !unchanged(seen_target, &now) {
                let answer = ctx.ask_conflict(
                    conflict_side(&source, seen_source),
                    conflict_side(&target, Some(&now)),
                    vec![
                        Answer::Overwrite,
                        Answer::OverwriteAll,
                        Answer::Skip,
                        Answer::SkipAll,
                        Answer::Abort,
                    ],
                )?;
                match answer {
                    Answer::Overwrite | Answer::OverwriteAll => {}
                    Answer::Abort => return Err(Abort::Stopped),
                    _ => {
                        ctx.add_bytes(seen_source.map(|s| s.size).unwrap_or(0));
                        break;
                    }
                }
            }
            if source_meta.is_dir() != now.is_dir {
                copy::refuse_directory_replacement(ctx, &target)?;
                break;
            }
            if !source_meta.is_dir() {
                copy::copy_leaf(
                    ctx,
                    &source,
                    target,
                    &source_meta,
                    options,
                    Some(existing),
                    copy::CopyMode::Copy,
                )?;
                return Ok(());
            }
            if plan.recursive {
                // The folder already exists; its contents have their own rows.
                break;
            }
        }
        make_parents(ctx, &target);
        if !source_meta.is_dir() || !plan.recursive {
            copy::copy_item_to(ctx, &source, &target, options)?;
            return Ok(());
        }
        match fs::create_dir(&target) {
            Ok(()) => ctx.record_created(&target),
            Err(e) => {
                if ctx.ask_error(&target, &VfsError::io(&e, &target))? {
                    continue;
                }
            }
        }
        break;
    }
    ctx.item_done();
    Ok(())
}

/// Makes the missing folders above `path`, the topmost on record.
fn make_parents(ctx: &OpContext, path: &Path) {
    let Some(parent) = path.parent() else { return };
    if parent.exists() {
        return;
    }
    let top = parent.ancestors().take_while(|a| !a.exists()).last().map(Path::to_path_buf);
    if fs::create_dir_all(parent).is_ok() {
        if let Some(top) = top {
            ctx.record_created(&top);
        }
    }
}

fn missing(path: &Path) -> bool {
    matches!(path.symlink_metadata(), Err(e) if e.kind() == std::io::ErrorKind::NotFound)
}

fn empty_folder(path: &Path) -> bool {
    fs::read_dir(path).is_ok_and(|mut entries| entries.next().is_none())
}

/// Deletion requires a one-sided row that is still one-sided. A recursive
/// folder row stands for the folder alone, including when filters are on.
fn can_delete(path: &Path, other: &Path, seen: Option<&SideInfo>, recursive: bool) -> bool {
    let Some(seen) = seen else { return false };
    missing(other)
        && path.symlink_metadata().is_ok_and(|meta| unchanged(Some(seen), &side_of(path, &meta)))
        && (!recursive || !seen.is_dir || empty_folder(path))
}

/// Trashes the items to delete (each still as the comparison saw it),
/// then the folders that emptied and are not on the other side.
fn delete_all(ctx: &OpContext, plan: &SyncPlan, items: &[&SyncItem]) -> Result<(), Abort> {
    let mut parents = BTreeMap::new();
    for batch in items.chunks(crate::delete::TRASH_BATCH) {
        ctx.check()?;
        let (paths, checks): (Vec<_>, Vec<_>) = batch
            .iter()
            .map(|item| {
                let (path, other, seen, opposite) = ends(plan, item);
                (path, (other, seen, opposite))
            })
            .unzip();
        let roots = |index: usize| {
            if batch[index].action == SyncAction::DeleteLeft {
                (&plan.left, &plan.right)
            } else {
                (&plan.right, &plan.left)
            }
        };
        let ready = |index: usize, path: &Path| {
            let (other, seen, opposite) = &checks[index];
            let (_, other_root) = roots(index);
            opposite.is_none() && other_root.is_dir() && can_delete(path, other, *seen, plan.recursive)
        };
        let mut remember_parents = |index: usize| {
            let (root, other_root) = roots(index);
            let here = paths[index].ancestors().skip(1);
            let there = checks[index].0.ancestors().skip(1);
            for (h, t) in here.zip(there) {
                if h == root || !h.starts_with(root) {
                    break;
                }
                parents.entry((h.to_path_buf(), t.to_path_buf())).or_insert_with(|| {
                    let identity = h.symlink_metadata().ok().and_then(|meta| directory_id(h, &meta));
                    (other_root, identity)
                });
            }
        };
        ctx.set_current(&paths[0]);
        let results = ferryx_vfs::trash::trash_items_when(&paths, ready);
        for (index, result) in results.iter().enumerate() {
            if matches!(result, Some(Ok(_))) {
                remember_parents(index);
            }
        }
        // Even an immediate Stop must leave every successful move undoable.
        for (index, mut failure) in crate::delete::record_trashed(ctx, results) {
            let path = &paths[index];
            ctx.set_current(path);
            loop {
                let Some(error) = failure else {
                    ctx.ask_skip(path, &changed_error(path))?;
                    break;
                };
                if !ctx.ask_error(path, &error)? {
                    break;
                }
                ctx.check()?;
                let retry =
                    ferryx_vfs::trash::trash_items_when(std::slice::from_ref(path), |_, p| ready(index, p));
                match retry.into_iter().next().flatten() {
                    Some(Ok(receipt)) => {
                        ctx.record(Change::Trashed { receipt });
                        remember_parents(index);
                        break;
                    }
                    Some(Err(e)) => failure = Some(e),
                    None => failure = None,
                }
            }
            ctx.item_done();
        }
    }
    // Deepest first, so a folder whose only content was an emptied folder
    // goes too. Never clean up a replacement at the old parent's name.
    let mut emptied: Vec<_> = parents.into_iter().collect();
    emptied.sort_by_key(|((h, _), _)| std::cmp::Reverse(h.components().count()));
    for ((here, there), (other_root, identity)) in emptied {
        ctx.check()?;
        let Some(expected) = identity else { continue };
        let result = ferryx_vfs::trash::trash_items_when(std::slice::from_ref(&here), |_, path| {
            other_root.is_dir()
                && missing(&there)
                && path.symlink_metadata().is_ok_and(|meta| directory_id(path, &meta) == Some(expected))
                && empty_folder(path)
        });
        if let Some(Some(Ok(receipt))) = result.into_iter().next() {
            ctx.record(Change::Trashed { receipt });
        }
    }
    Ok(())
}

// ─── Compare Folders: contents ───

/// Two files to compare byte for byte.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ContentPair {
    pub left: PathBuf,
    pub right: PathBuf,
}

/// Compares each pair as an operation (bytes as progress); the indexes of
/// the pairs that differ (or could not be read) go to `differing`.
pub fn compare_pairs(
    ctx: &OpContext,
    pairs: &[ContentPair],
    differing: &Mutex<Vec<usize>>,
) -> Result<(), Abort> {
    let sizes: Vec<u64> = pairs.iter().map(|p| fs::metadata(&p.left).map(|m| m.len()).unwrap_or(0)).collect();
    ctx.set_totals(sizes.iter().sum(), pairs.len() as u64);
    let mut ba = vec![0u8; COMPARE_BUFFER];
    let mut bb = vec![0u8; COMPARE_BUFFER];
    let stop = AtomicBool::new(false);
    for (index, pair) in pairs.iter().enumerate() {
        ctx.check()?;
        ctx.set_current(&pair.left);
        let mut read = 0u64;
        let mut failure: Option<Abort> = None;
        // A pause waits between reads; a stop ends the file under way.
        let result = contents_equal(&pair.left, &pair.right, &mut ba, &mut bb, &stop, &mut |n| {
            read += n;
            ctx.add_bytes(n);
            if let Err(abort) = ctx.check() {
                failure = Some(abort);
                stop.store(true, Ordering::Relaxed);
            }
        });
        if let Some(abort) = failure {
            return Err(abort);
        }
        let same = match result {
            Ok(Some(same)) => same,
            Ok(None) => return Err(Abort::Cancelled),
            Err(e) => {
                ctx.record_error(&pair.left, e.message);
                false
            }
        };
        // What was not read of a file that differed early still counts.
        ctx.add_bytes(sizes[index].saturating_sub(read));
        if !same {
            differing.lock().push(index);
        }
        ctx.item_done();
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn request(left: &Path, right: &Path) -> CompareRequest {
        CompareRequest {
            left: left.to_path_buf(),
            right: right.to_path_buf(),
            recursive: true,
            compare_content: false,
            time_tolerance_ms: 1000,
            name_mask: String::new(),
            include_hidden: false,
            case_sensitive: false,
        }
    }

    fn rows(request: &CompareRequest) -> Vec<CompareRow> {
        let mut out = Vec::new();
        compare(
            request,
            &AtomicBool::new(false),
            Duration::ZERO,
            &mut |r| out.push(r),
            &mut |_| {},
            &mut |_, _| {},
        )
        .unwrap();
        out
    }

    fn set_time(path: &Path, seconds: i64) {
        let time = filetime::FileTime::from_unix_time(seconds, 0);
        filetime::set_file_mtime(path, time).unwrap();
    }

    fn states(rows: &[CompareRow]) -> Vec<(String, RowState)> {
        rows.iter().map(|r| (r.left_rel.clone(), r.state)).collect()
    }

    struct Trees {
        _dir: tempfile::TempDir,
        left: PathBuf,
        right: PathBuf,
    }

    fn trees() -> Trees {
        let dir = tempfile::tempdir().unwrap();
        let left = dir.path().join("L");
        let right = dir.path().join("R");
        fs::create_dir_all(left.join("sub")).unwrap();
        fs::create_dir_all(right.join("sub")).unwrap();
        fs::create_dir_all(left.join("only/deep")).unwrap();
        fs::create_dir_all(right.join("emptyright")).unwrap();
        for (path, body, time) in [
            (left.join("same.txt"), "same", 1000),
            (right.join("same.txt"), "same", 1000),
            (left.join("newer.txt"), "new", 2000),
            (right.join("newer.txt"), "old", 1000),
            (left.join("older.txt"), "a", 1000),
            (right.join("older.txt"), "b", 3000),
            (left.join("sub/diff.txt"), "abc", 1000),
            (right.join("sub/diff.txt"), "abcd", 1000),
            (left.join("only/deep/x.txt"), "x", 1000),
            (right.join("right.txt"), "r", 1000),
            (left.join("Case.txt"), "c", 1000),
            (right.join("case.TXT"), "c", 1000),
        ] {
            fs::write(&path, body).unwrap();
            set_time(&path, time);
        }
        fs::create_dir_all(left.join("kind")).unwrap();
        fs::write(right.join("kind"), "file").unwrap();
        Trees { _dir: dir, left, right }
    }

    #[test]
    fn compares_two_trees() {
        let t = trees();
        let found = rows(&request(&t.left, &t.right));
        assert_eq!(
            states(&found),
            vec![
                ("Case.txt".to_string(), RowState::Equal),
                ("kind".to_string(), RowState::Conflict),
                ("newer.txt".to_string(), RowState::LeftNewer),
                ("older.txt".to_string(), RowState::RightNewer),
                ("right.txt".to_string(), RowState::RightOnly),
                ("same.txt".to_string(), RowState::Equal),
                ("emptyright".to_string(), RowState::RightOnly),
                ("only/deep/x.txt".to_string(), RowState::LeftOnly),
                ("sub/diff.txt".to_string(), RowState::Different),
            ]
        );
        // Matched ignoring case: each side keeps its own name.
        assert_eq!(found[0].right_rel, "case.TXT");
        assert!(found[6].is_dir);
    }

    #[test]
    fn case_sensitive_names_stay_apart_and_masks_filter() {
        let t = trees();
        let mut req = request(&t.left, &t.right);
        req.case_sensitive = true;
        req.name_mask = "*.txt".to_string();
        let found = states(&rows(&req));
        assert!(found.contains(&("Case.txt".to_string(), RowState::LeftOnly)));
        // The file `kind` on the right is masked out; the empty folder of
        // that name on the left stays, as a folder on one side.
        assert!(found.contains(&("kind".to_string(), RowState::LeftOnly)));
        // case.TXT matches `*.txt` (masks ignore case), and is right only.
        assert!(found.iter().any(|(rel, state)| rel == "case.TXT" && *state == RowState::RightOnly));
    }

    #[test]
    fn top_level_only_and_contents() {
        let t = trees();
        let mut req = request(&t.left, &t.right);
        req.recursive = false;
        let found = states(&rows(&req));
        assert!(found.contains(&("only".to_string(), RowState::LeftOnly)));
        assert!(!found.iter().any(|(rel, _)| rel.contains('/')));
        assert!(!found.iter().any(|(rel, _)| rel == "sub"));

        // Same size, other bytes, other times: contents decide.
        fs::write(t.left.join("newer.txt"), "same").unwrap();
        fs::write(t.right.join("newer.txt"), "same").unwrap();
        set_time(&t.left.join("newer.txt"), 5000);
        let mut req = request(&t.left, &t.right);
        req.compare_content = true;
        let found = states(&rows(&req));
        assert!(found.contains(&("newer.txt".to_string(), RowState::Equal)));
        assert!(found.contains(&("older.txt".to_string(), RowState::RightNewer)));
    }

    #[test]
    fn a_missing_root_is_an_error() {
        let dir = tempfile::tempdir().unwrap();
        let result = compare(
            &request(&dir.path().join("nope"), dir.path()),
            &AtomicBool::new(false),
            Duration::ZERO,
            &mut |_| {},
            &mut |_| {},
            &mut |_, _| {},
        );
        assert!(result.is_err());
    }

    fn plan_of(t: &Trees, rows: &[CompareRow], pick: impl Fn(&CompareRow) -> Option<SyncAction>) -> SyncPlan {
        SyncPlan {
            left: t.left.clone(),
            right: t.right.clone(),
            recursive: true,
            items: rows
                .iter()
                .filter_map(|r| {
                    pick(r).map(|action| SyncItem {
                        left_rel: r.left_rel.clone(),
                        right_rel: r.right_rel.clone(),
                        is_dir: r.is_dir,
                        action,
                        left: r.left.clone(),
                        right: r.right.clone(),
                    })
                })
                .collect(),
            preserve_attributes: true,
            verify: true,
        }
    }

    fn detached() -> OpContext {
        OpContext::detached(&OpRequest {
            kind: OpKind::Synchronize,
            sources: Vec::new(),
            archive: None,
            destination: None,
            new_name: None,
            options: OpOptions::default(),
        })
    }

    #[test]
    fn synchronizes_both_ways_and_records() {
        let t = trees();
        let found = rows(&request(&t.left, &t.right));
        let plan = plan_of(&t, &found, |r| match r.state {
            RowState::LeftOnly | RowState::LeftNewer => Some(SyncAction::CopyToRight),
            RowState::RightOnly | RowState::RightNewer => Some(SyncAction::CopyToLeft),
            _ => None,
        });
        let ctx = detached();
        run_sync(&ctx, &plan).unwrap();
        assert_eq!(fs::read_to_string(t.right.join("newer.txt")).unwrap(), "new");
        assert_eq!(fs::read_to_string(t.left.join("older.txt")).unwrap(), "b");
        assert_eq!(fs::read_to_string(t.right.join("only/deep/x.txt")).unwrap(), "x");
        assert_eq!(fs::read_to_string(t.left.join("right.txt")).unwrap(), "r");
        assert!(t.left.join("emptyright").is_dir());
        assert_eq!(ctx.snapshot().bytes_total, 6);
        assert!(ctx.snapshot().errors.is_empty());
        let recorded = ctx.recorded();
        assert!(recorded.contains(&Change::Overwritten { path: t.right.join("newer.txt") }));
        // The new folder on the right is one record with its contents.
        assert!(recorded
            .iter()
            .any(|c| matches!(c, Change::Created { path, .. } if path == &t.right.join("only"))));
        // A second comparison finds them alike.
        let again = rows(&request(&t.left, &t.right));
        assert!(again
            .iter()
            .all(|r| matches!(r.state, RowState::Equal | RowState::Different | RowState::Conflict)));
    }

    #[test]
    fn an_unreadable_branch_does_not_make_rows_one_sided() {
        let t = trees();
        let branch = t.left.join("sub");
        let mut found = Vec::new();
        let mut errors = Vec::new();
        compare(
            &request(&t.left, &t.right),
            &AtomicBool::new(false),
            Duration::ZERO,
            &mut |row| found.push(row),
            &mut |progress| {
                // The name was paired, but the folder disappears before read_dir.
                if progress.current.as_deref() == Some("sub") && branch.exists() {
                    fs::rename(&branch, t.left.join("moved")).unwrap();
                }
            },
            &mut |path, _| errors.push(path),
        )
        .unwrap();
        assert_eq!(errors, [branch.display().to_string()]);
        assert!(!found.iter().any(|row| row.right_rel.starts_with("sub/")));
        assert!(found.iter().any(|row| row.left_rel == "only/deep/x.txt"));
    }

    #[test]
    fn a_recursive_folder_deletion_requires_the_same_empty_folder() {
        let t = trees();
        let folder = t.right.join("emptyright");
        let other = t.left.join("emptyright");
        set_time(&folder, 1000);
        let found = rows(&request(&t.left, &t.right));
        let row = found.iter().find(|row| row.right_rel == "emptyright").unwrap();
        let seen = row.right.as_ref();
        assert!(can_delete(&folder, &other, seen, true));

        fs::write(folder.join(".hidden"), "new").unwrap();
        set_time(&folder, 1000);
        assert!(!can_delete(&folder, &other, seen, true));

        fs::rename(&folder, t.right.join("moved")).unwrap();
        fs::create_dir(&folder).unwrap();
        set_time(&folder, 1000);
        assert!(!can_delete(&folder, &other, seen, true));
    }

    #[test]
    fn a_deletion_is_skipped_when_the_other_side_appears() {
        let t = trees();
        let found = rows(&request(&t.left, &t.right));
        let plan = plan_of(&t, &found, |r| (r.right_rel == "right.txt").then_some(SyncAction::DeleteRight));
        fs::write(t.left.join("right.txt"), "new").unwrap();
        let ctx = detached();
        run_sync(&ctx, &plan).unwrap();
        assert_eq!(fs::read(t.right.join("right.txt")).unwrap(), b"r");
        assert_eq!(ctx.snapshot().items_done, 1);
        assert_eq!(ctx.snapshot().errors.len(), 1);
        assert!(ctx.recorded().is_empty());

        fs::rename(&t.left, t.left.with_file_name("moved")).unwrap();
        let ctx = detached();
        run_sync(&ctx, &plan).unwrap();
        assert_eq!(fs::read(t.right.join("right.txt")).unwrap(), b"r");
        assert_eq!(ctx.snapshot().items_done, 1);
        assert_eq!(ctx.snapshot().errors.len(), 1);
        assert!(ctx.recorded().is_empty());
    }

    #[test]
    fn a_changed_source_requires_a_new_comparison_instead_of_retry() {
        use crate::{runner::Journaling, Runner};
        let t = trees();
        let found = rows(&request(&t.left, &t.right));
        let plan = plan_of(&t, &found, |r| (r.left_rel == "older.txt").then_some(SyncAction::CopyToLeft));
        assert_eq!(plan.items.len(), 1);
        fs::write(t.right.join("older.txt"), "changed source").unwrap();
        let runner = Runner::new();
        let (tx, rx) = std::sync::mpsc::channel();
        runner.set_listener(std::sync::Arc::new(move |p| {
            let _ = tx.send(p);
        }));
        let req = OpRequest {
            kind: OpKind::Synchronize,
            sources: vec![t.left.clone()],
            archive: None,
            destination: Some(t.right.clone()),
            new_name: None,
            options: OpOptions::default(),
        };
        let id = runner.start_job(req, Journaling::Off, Box::new(move |ctx| run_sync(ctx, &plan)));
        let mut asked = false;
        loop {
            let progress = rx.recv_timeout(Duration::from_secs(10)).unwrap();
            if let Some(question) = progress.question {
                assert!(!question.answers.contains(&Answer::Retry));
                runner.answer(id, question.id, Answer::Skip);
                asked = true;
            }
            if progress.state.is_finished() {
                assert!(asked);
                assert_eq!(progress.state, OpState::DoneWithErrors);
                assert_eq!(fs::read(t.left.join("older.txt")).unwrap(), b"a");
                break;
            }
        }
    }

    #[test]
    fn what_changed_after_the_comparison_is_asked_about() {
        let t = trees();
        let found = rows(&request(&t.left, &t.right));
        // A source changed since: an error, and the copy is skipped.
        let plan = plan_of(&t, &found, |r| (r.left_rel == "older.txt").then_some(SyncAction::CopyToLeft));
        fs::write(t.right.join("older.txt"), "changed source").unwrap();
        let ctx = detached();
        run_sync(&ctx, &plan).unwrap();
        assert_eq!(fs::read_to_string(t.left.join("older.txt")).unwrap(), "a");
        assert_eq!(ctx.snapshot().errors.len(), 1);
        // A target that appeared since is a conflict question; nobody is
        // here to answer, so its first answer (Overwrite) stands, and the
        // replaced item is on record as lost.
        let plan =
            plan_of(&t, &found, |r| (r.left_rel == "only/deep/x.txt").then_some(SyncAction::CopyToRight));
        fs::create_dir_all(t.right.join("only/deep")).unwrap();
        fs::write(t.right.join("only/deep/x.txt"), "appeared").unwrap();
        let ctx = detached();
        run_sync(&ctx, &plan).unwrap();
        assert_eq!(fs::read_to_string(t.right.join("only/deep/x.txt")).unwrap(), "x");
        assert!(ctx.recorded().contains(&Change::Overwritten { path: t.right.join("only/deep/x.txt") }));
    }

    #[cfg(unix)]
    #[test]
    fn a_sync_copy_failure_preserves_the_destination() {
        use std::os::unix::fs::PermissionsExt;
        let t = trees();
        let source = t.left.join("newer.txt");
        let target = t.right.join("newer.txt");
        fs::set_permissions(&source, fs::Permissions::from_mode(0o000)).unwrap();
        if fs::File::open(&source).is_ok() {
            return; // This process can read files without permissions.
        }
        let found = rows(&request(&t.left, &t.right));
        let mut plan =
            plan_of(&t, &found, |r| (r.left_rel == "newer.txt").then_some(SyncAction::CopyToRight));
        plan.preserve_attributes = false;
        let ctx = detached();
        run_sync(&ctx, &plan).unwrap();
        assert_eq!(ctx.snapshot().errors.len(), 1);
        assert_eq!(fs::read(&target).unwrap(), b"old");
        assert!(ctx.recorded().is_empty());
    }

    #[test]
    fn sync_refuses_replacement_between_a_directory_and_a_file() {
        let t = trees();
        let left = t.left.join("kind");
        let right = t.right.join("kind");
        fs::write(left.join("child"), b"directory contents").unwrap();
        let found = rows(&request(&t.left, &t.right));
        for action in [SyncAction::CopyToRight, SyncAction::CopyToLeft] {
            let plan = plan_of(&t, &found, |r| (r.left_rel == "kind").then_some(action));
            let ctx = detached();
            run_sync(&ctx, &plan).unwrap();
            assert_eq!(fs::read(&right).unwrap(), b"file");
            assert_eq!(fs::read(left.join("child")).unwrap(), b"directory contents");
            assert_eq!(ctx.snapshot().errors.len(), 1);
            assert!(ctx.recorded().is_empty());
        }
    }

    #[cfg(unix)]
    #[test]
    fn a_sync_copy_publishes_a_relative_symlink() {
        let t = trees();
        let source = t.left.join("link");
        let target = t.right.join("link");
        let value = Path::new("sub/diff.txt");
        std::os::unix::fs::symlink(value, &source).unwrap();
        fs::write(&target, b"existing").unwrap();
        let found = rows(&request(&t.left, &t.right));
        let plan = plan_of(&t, &found, |r| (r.left_rel == "link").then_some(SyncAction::CopyToRight));
        let ctx = detached();
        run_sync(&ctx, &plan).unwrap();
        assert_eq!(fs::read_link(&target).unwrap(), value);
        assert!(ctx.snapshot().errors.is_empty());
        assert_eq!(ctx.recorded(), vec![Change::Overwritten { path: target }]);
    }

    #[test]
    fn deletions_go_to_the_trash_with_emptied_folders() {
        let home = ferryx_vfs::system::home_dir();
        let Ok(dir) = tempfile::Builder::new().prefix(".ferryx-sync-test").tempdir_in(&home) else { return };
        let left = dir.path().join("L");
        let right = dir.path().join("R");
        fs::create_dir_all(left.join("gone/inner")).unwrap();
        fs::create_dir_all(&right).unwrap();
        fs::write(left.join("gone/inner/a.txt"), "a").unwrap();
        let t = Trees { _dir: dir, left, right };
        let found = rows(&request(&t.left, &t.right));
        let plan = plan_of(&t, &found, |_| Some(SyncAction::DeleteLeft));
        let ctx = detached();
        run_sync(&ctx, &plan).unwrap();
        if !ferryx_vfs::trash::put_back_supported() {
            return;
        }
        assert!(!t.left.join("gone").exists());
        let trashed = ctx.recorded().iter().filter(|c| matches!(c, Change::Trashed { .. })).count();
        assert_eq!(trashed, 3);
        // Leave the user's trash as it was: the folders first.
        for change in ctx.recorded().into_iter().rev() {
            if let Change::Trashed { receipt } = change {
                let _ = ferryx_vfs::trash::put_back(&receipt);
            }
        }
    }

    #[test]
    fn names_pair_across_unicode_forms_in_natural_order() {
        let item = |name: &str| Item {
            name: name.to_string(),
            side: SideInfo {
                size: 0,
                modified_ms: None,
                is_dir: false,
                is_symlink: false,
                directory_identity: None,
            },
        };
        let left = vec![item("file10"), item("Caf\u{e9}.txt"), item("file2"), item("only left")];
        let right = vec![item("Cafe\u{301}.txt"), item("FILE2"), item("file10")];
        let pairs = pair(left, right, false);
        let names: Vec<(Option<&str>, Option<&str>)> = pairs
            .iter()
            .map(|(l, r)| (l.as_ref().map(|i| i.name.as_str()), r.as_ref().map(|i| i.name.as_str())))
            .collect();
        assert_eq!(
            names,
            [
                (Some("Caf\u{e9}.txt"), Some("Cafe\u{301}.txt")),
                (Some("file2"), Some("FILE2")),
                (Some("file10"), Some("file10")),
                (Some("only left"), None),
            ]
        );
        let apart = pair(vec![item("file2")], vec![item("FILE2")], true);
        assert_eq!(apart.len(), 2);
        let exact = pair(vec![item("é")], vec![item("é"), item("e\u{301}")], true);
        assert!(exact.iter().any(|(l, r)| l.is_some() && r.as_ref().is_some_and(|item| item.name == "é")));
        assert_eq!(pair(vec![item("Aa"), item("aA")], vec![item("AA")], false).len(), 3);
    }

    /// Times comparing two generated trees, names only and with the
    /// contents of big files, warm in the cache: `cargo test --release -p
    /// ferryx_ops sync_bench -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn sync_bench() {
        let dir = tempfile::tempdir().unwrap();
        let (left, right) = (dir.path().join("L"), dir.path().join("R"));
        for side in [&left, &right] {
            for d in 0..20 {
                let folder = side.join(format!("folder {d}"));
                fs::create_dir_all(&folder).unwrap();
                for f in 0..2_000 {
                    let name =
                        if f % 3 == 0 { format!("Фото {f}.jpg") } else { format!("file {f} v2.txt") };
                    fs::write(folder.join(name), b"").unwrap();
                }
            }
        }
        let big = vec![7u8; 64 << 20];
        let (big_left, big_right) = (dir.path().join("BL"), dir.path().join("BR"));
        for side in [&big_left, &big_right] {
            fs::create_dir_all(side).unwrap();
            for i in 0..16 {
                fs::write(side.join(format!("big{i}.bin")), &big).unwrap();
            }
        }
        for (label, l, r, contents) in [
            ("names, 40 000 files a side", &left, &right, false),
            ("contents, 16 × 64 MB", &big_left, &big_right, true),
        ] {
            let mut req = request(l, r);
            req.compare_content = contents;
            let mut best = Duration::MAX;
            let mut count = 0;
            for _ in 0..3 {
                let start = Instant::now();
                count = rows(&req).len();
                best = best.min(start.elapsed());
            }
            println!("{label}: {count} rows in {best:?}");
        }
    }

    #[test]
    fn compares_pairs_of_files() {
        let dir = tempfile::tempdir().unwrap();
        let p = |n: &str, body: &str| {
            let path = dir.path().join(n);
            fs::write(&path, body).unwrap();
            path
        };
        let pairs = vec![
            ContentPair { left: p("a1", "same"), right: p("a2", "same") },
            ContentPair { left: p("b1", "left"), right: p("b2", "rite") },
            ContentPair { left: p("c1", "x"), right: dir.path().join("missing") },
        ];
        let ctx = detached();
        let differing = Mutex::new(Vec::new());
        compare_pairs(&ctx, &pairs, &differing).unwrap();
        assert_eq!(*differing.lock(), vec![1, 2]);
        assert_eq!(ctx.snapshot().errors.len(), 1);
        assert_eq!(ctx.snapshot().bytes_done, ctx.snapshot().bytes_total);
    }
}
