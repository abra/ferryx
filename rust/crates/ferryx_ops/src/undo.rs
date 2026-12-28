//! Undo and redo: a journal step walked back, change by change, as an
//! operation with progress.
//!
//! Before a walk, [`check`] looks at every change: an item a step made
//! must still be there, the place an item goes back to must be free, a
//! trashed item must still be in the trash. A change that cannot be done
//! is reported by path and left out; the walk does the rest, last change
//! first, and records what it did (the step for the other direction) and
//! what it left (back on its own stack).

use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

use ferryx_vfs::error::VfsError;
use ferryx_vfs::native::rename_noreplace;
use ferryx_vfs::trash::{self, TrashReceipt};
use serde::{Deserialize, Serialize};

use crate::copy;
use crate::delete::{record_trashed, TRASH_BATCH};
use crate::identity::FileIdentity;
use crate::journal::{Change, Direction, Fingerprint, Step};
use crate::runner::{Job, Journaling, OpContext, Runner};
use crate::types::*;

/// Why a change cannot be walked back as it was.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum IssueKind {
    /// The item the change left is gone (deleted, moved away).
    Missing,
    /// The place the item goes back to is taken.
    Occupied,
    /// The item changed since: it still goes, but the user should know.
    Changed,
    /// The item at this path is no longer the recorded object.
    Replaced,
    /// The step overwrote the item: its earlier contents are gone.
    Lost,
    /// The trashed item is no longer in the trash.
    NotInTrash,
    /// Putting items back from the trash is not possible on this desktop.
    Unsupported,
    /// The step changed more items than the journal keeps.
    Truncated,
}

impl IssueKind {
    /// Whether the change is left out (else it is a warning).
    pub fn blocks(self) -> bool {
        !matches!(self, IssueKind::Changed | IssueKind::Lost)
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Issue {
    pub kind: IssueKind,
    pub path: PathBuf,
}

/// What walking a step would do.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Check {
    pub issues: Vec<Issue>,
    /// Changes that can be walked back.
    pub doable: u64,
    /// Changes that do something when walked back (an overwrite does
    /// nothing).
    pub total: u64,
}

/// Paths the walk empties (where an item leaves) and fills (where an item
/// comes back).
fn vacated(step: &Step) -> HashSet<&Path> {
    if step.changes.iter().all(|c| matches!(c, Change::Created { .. } | Change::Overwritten { .. })) {
        return HashSet::new();
    }
    let mut paths: HashSet<_> = step
        .changes
        .iter()
        .filter_map(|c| match c {
            Change::Moved { to, identity, .. }
            | Change::Created { path: to, identity, .. }
            | Change::MoveFolderCreated { path: to, identity }
                if matching_identity(to, *identity).is_ok() =>
            {
                Some(to.as_path())
            }
            _ => None,
        })
        .collect();
    for change in &step.changes {
        if let Change::Moved { from, to, .. } = change {
            if from.symlink_metadata().is_ok() && !paths.contains(from.as_path()) {
                paths.remove(to.as_path());
            }
        }
    }
    // Children are recorded after the folder made to hold them. A folder
    // stays if any current child is unrelated or cannot be moved out.
    for change in step.changes.iter().rev() {
        if let Change::MoveFolderCreated { path, .. } = change {
            if paths.contains(path.as_path())
                && !fs::read_dir(path).is_ok_and(|mut children| {
                    children.all(|child| child.is_ok_and(|entry| paths.contains(entry.path().as_path())))
                })
            {
                paths.remove(path.as_path());
            }
        }
    }
    paths
}

fn matching_identity(path: &Path, expected: Option<FileIdentity>) -> Result<FileIdentity, IssueKind> {
    match FileIdentity::of(path) {
        Ok(identity) if expected == Some(identity) => Ok(identity),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Err(IssueKind::Missing),
        _ => Err(IssueKind::Replaced),
    }
}

/// Looks at every change of `step` against the disk.
pub fn check(step: &Step) -> Check {
    let mut issues = Vec::new();
    let mut doable = 0u64;
    let mut total = 0u64;
    if step.truncated {
        return Check {
            issues: vec![Issue { kind: IssueKind::Truncated, path: PathBuf::from(&step.first_name) }],
            doable: 0,
            total: step.items,
        };
    }
    let vacated = vacated(step);
    let taken = |path: &Path| path.symlink_metadata().is_ok() && !vacated.contains(path);
    let receipts: Vec<&TrashReceipt> = step
        .changes
        .iter()
        .filter_map(|c| match c {
            Change::Trashed { receipt } => Some(receipt),
            _ => None,
        })
        .collect();
    let mut in_trash = trash::are_in_trash(&receipts).into_iter();
    for change in &step.changes {
        let issue = match change {
            Change::Created { path, identity, fingerprint } => {
                total += 1;
                if let Err(kind) = matching_identity(path, *identity) {
                    Some(Issue { kind, path: path.clone() })
                } else if fingerprint.is_some() && Fingerprint::of(path) != *fingerprint {
                    issues.push(Issue { kind: IssueKind::Changed, path: path.clone() });
                    None
                } else {
                    None
                }
            }
            Change::Moved { from, to, identity } => {
                total += 1;
                if let Err(kind) = matching_identity(to, *identity) {
                    Some(Issue { kind, path: to.clone() })
                } else if taken(from) {
                    Some(Issue { kind: IssueKind::Occupied, path: from.clone() })
                } else {
                    None
                }
            }
            Change::Trashed { receipt } => {
                total += 1;
                let present = in_trash.next().unwrap_or(false);
                if !trash::put_back_supported() || receipt.token.is_none() {
                    Some(Issue { kind: IssueKind::Unsupported, path: receipt.original.clone() })
                } else if !present {
                    Some(Issue { kind: IssueKind::NotInTrash, path: receipt.original.clone() })
                } else if taken(&receipt.original) {
                    Some(Issue { kind: IssueKind::Occupied, path: receipt.original.clone() })
                } else {
                    None
                }
            }
            Change::FolderRemoved { path } => {
                total += 1;
                match path.symlink_metadata() {
                    Ok(meta) if !meta.is_dir() && !vacated.contains(path.as_path()) => {
                        Some(Issue { kind: IssueKind::Occupied, path: path.clone() })
                    }
                    _ => None,
                }
            }
            Change::MoveFolderCreated { path, identity } => {
                total += 1;
                let kind = matching_identity(path, *identity)
                    .err()
                    .or_else(|| (!vacated.contains(path.as_path())).then_some(IssueKind::Occupied));
                kind.map(|kind| Issue { kind, path: path.clone() })
            }
            Change::Overwritten { path } => {
                issues.push(Issue { kind: IssueKind::Lost, path: path.clone() });
                None
            }
        };
        match issue {
            Some(issue) => issues.push(issue),
            None if !matches!(change, Change::Overwritten { .. }) => doable += 1,
            None => {}
        }
    }
    Check { issues, doable, total }
}

/// Starts the walk of the step `id` on top of `direction`'s stack as an
/// operation; answers its id, or `None` when that step is not on top.
pub fn start(runner: &Runner, direction: Direction, id: u64) -> Option<u64> {
    let step = runner.journal().take(direction, id)?;
    let kind = match direction {
        Direction::Undo => OpKind::Undo,
        Direction::Redo => OpKind::Redo,
    };
    let request = OpRequest {
        kind,
        sources: affected(&step),
        archive: None,
        destination: None,
        new_name: None,
        options: OpOptions::default(),
    };
    let walked = step.clone();
    let job: Job = Box::new(move |ctx: &OpContext| run(ctx, &walked));
    Some(runner.start_job(request, Journaling::Walk { direction, step: Box::new(step) }, job))
}

/// The items a walk of `step` touches, as the operation's sources (a few
/// are enough for the card).
fn affected(step: &Step) -> Vec<PathBuf> {
    step.changes
        .iter()
        .filter_map(|c| match c {
            Change::Created { path, .. }
            | Change::MoveFolderCreated { path, .. }
            | Change::FolderRemoved { path } => Some(path.clone()),
            Change::Moved { to, .. } => Some(to.clone()),
            Change::Trashed { receipt } => Some(receipt.original.clone()),
            Change::Overwritten { .. } => None,
        })
        .take(1000)
        .collect()
}

/// An item moved aside under a temporary name, because its place back was
/// still taken by another item of the step (names that swapped).
struct Staged {
    temp: PathBuf,
    from: PathBuf,
    to: PathBuf,
    identity: Option<FileIdentity>,
}

/// Walks `step` back: the inverse of each change, last first. What is done
/// goes on record (the step for the other direction); a change that
/// cannot be done is reported and recorded as left.
pub fn run(ctx: &OpContext, step: &Step) -> Result<(), Abort> {
    if step.truncated {
        ctx.record_error(Path::new(&step.first_name), "operation too large to record for undo".to_string());
        return Err(Abort::Stopped);
    }
    let changes: Vec<&Change> = step.changes.iter().rev().collect();
    ctx.set_totals(0, changes.len() as u64);
    let vacated: HashSet<PathBuf> = vacated(step).into_iter().map(Path::to_path_buf).collect();
    let mut walk = Walk { ctx, vacated, staged: Vec::new(), left: Vec::new() };
    let outcome = walk.all(&changes);
    // Whatever stands aside goes to its place now, even on a stop.
    walk.land_staged();
    // The changes not done, in their own order, for the next walk.
    for change in walk.left.into_iter().rev() {
        ctx.record_left(change);
    }
    outcome
}

struct Walk<'a> {
    ctx: &'a OpContext,
    vacated: HashSet<PathBuf>,
    staged: Vec<Staged>,
    /// Not done, in walk order.
    left: Vec<Change>,
}

impl Walk<'_> {
    fn all(&mut self, changes: &[&Change]) -> Result<(), Abort> {
        let mut i = 0;
        while i < changes.len() {
            if let Err(abort) = self.ctx.check() {
                self.left.extend(changes[i..].iter().map(|c| (*c).clone()));
                return Err(abort);
            }
            // Runs of items to trash or to put back go together: the
            // freedesktop trash is listed once per run.
            let run_end = |pred: fn(&Change) -> bool| {
                let mut end = i;
                while end < changes.len() && end - i < TRASH_BATCH && pred(changes[end]) {
                    end += 1;
                }
                end
            };
            let outcome = match changes[i] {
                Change::Created { .. } => {
                    let end = run_end(|c| matches!(c, Change::Created { .. }));
                    let outcome = self.trash(&changes[i..end]);
                    i = end;
                    outcome
                }
                Change::Trashed { .. } => {
                    let end = run_end(|c| matches!(c, Change::Trashed { .. }));
                    let outcome = self.put_back(&changes[i..end]);
                    i = end;
                    outcome
                }
                change => {
                    i += 1;
                    self.one(change)
                }
            };
            if let Err(abort) = outcome {
                self.left.extend(changes[i..].iter().map(|c| (*c).clone()));
                return Err(abort);
            }
        }
        Ok(())
    }

    /// Created items go to the trash. Check identity at each move, even
    /// if the preview found all items intact.
    fn trash(&mut self, changes: &[&Change]) -> Result<(), Abort> {
        let mut keep = [false; TRASH_BATCH];
        let paths: Vec<_> = changes
            .iter()
            .map(|change| {
                let Change::Created { path, .. } = change else { unreachable!() };
                path
            })
            .collect();
        self.ctx.set_current(paths[0]);
        let results = trash::trash_items_when(&paths, |index, path| {
            let Change::Created { identity, .. } = changes[index] else { unreachable!() };
            self.ready_to_trash(path, *identity, &mut keep[index])
        });
        let pending = record_trashed(self.ctx, results);
        self.retry_batch(changes, pending, keep)
    }

    fn ready_to_trash(&mut self, path: &Path, identity: Option<FileIdentity>, keep: &mut bool) -> bool {
        match self.verify_source(path, identity) {
            Ok(_) => true,
            Err(issue) => {
                *keep = issue != IssueKind::Missing;
                false
            }
        }
    }

    /// Trashed items come back from the trash. Like trashing, putting
    /// back has already completed for the whole batch when it returns.
    fn put_back(&mut self, changes: &[&Change]) -> Result<(), Abort> {
        let receipts: Vec<_> = changes
            .iter()
            .map(|change| {
                let Change::Trashed { receipt } = change else { unreachable!() };
                receipt
            })
            .collect();
        self.ctx.set_current(&receipts[0].original);
        let mut failures = Vec::new();
        for (index, outcome) in trash::put_back_all(&receipts).into_iter().enumerate() {
            match outcome {
                Ok(()) => {
                    self.ctx.record(Change::created(&receipts[index].original));
                    self.ctx.item_done();
                }
                Err(error) => failures.push((index, Some(error))),
            }
        }
        self.retry_batch(changes, failures, [false; TRASH_BATCH])
    }

    /// A stop while asking about one failure leaves it and all unhandled
    /// failures on this stack, in order, alongside any replaced items.
    fn retry_batch(
        &mut self,
        changes: &[&Change],
        pending: Vec<(usize, Option<VfsError>)>,
        mut keep: [bool; TRASH_BATCH],
    ) -> Result<(), Abort> {
        let mut outcome = Ok(());
        for (index, error) in pending {
            let change = changes[index];
            if let Some(error) = error {
                keep[index] = true;
                if outcome.is_ok() {
                    outcome = self.retry(change, error, &mut keep[index]);
                }
            }
            if keep[index] {
                self.left.push(change.clone());
            }
            if outcome.is_ok() {
                self.ctx.item_done();
            }
        }
        outcome
    }

    fn retry(&mut self, change: &Change, mut error: VfsError, keep: &mut bool) -> Result<(), Abort> {
        let path = match change {
            Change::Created { path, .. } => path,
            Change::Trashed { receipt } => &receipt.original,
            _ => unreachable!(),
        };
        self.ctx.set_current(path);
        while self.ctx.ask_error(path, &error)? {
            self.ctx.check()?;
            let result = match change {
                Change::Created { identity, .. } => {
                    let retry = trash::trash_items_when(std::slice::from_ref(path), |_, path| {
                        self.ready_to_trash(path, *identity, keep)
                    });
                    let Some(result) = retry.into_iter().next().flatten() else { break };
                    result.map(|receipt| Change::Trashed { receipt })
                }
                Change::Trashed { receipt } => trash::put_back(receipt).map(|()| Change::created(path)),
                _ => unreachable!(),
            };
            match result {
                Ok(inverse) => {
                    self.ctx.record(inverse);
                    *keep = false;
                    break;
                }
                Err(next) => error = next,
            }
        }
        Ok(())
    }

    fn one(&mut self, change: &Change) -> Result<(), Abort> {
        match change {
            Change::Moved { from, to, identity } => self.move_back(from, to, *identity, change)?,
            Change::MoveFolderCreated { path, identity } => {
                self.ctx.set_current(path);
                if self.checked_move_source(path, *identity, change).is_some() {
                    match fs::remove_dir(path) {
                        Ok(()) => self.ctx.record(Change::FolderRemoved { path: path.clone() }),
                        Err(error) => {
                            self.ctx.record_error(path, VfsError::io(&error, path).message);
                            self.left.push(change.clone());
                        }
                    }
                }
            }
            Change::FolderRemoved { path } => {
                self.ctx.set_current(path);
                self.make_parents(path);
                match path.symlink_metadata() {
                    Ok(meta) if meta.is_dir() => {}
                    Ok(_) => {
                        let error = VfsError::new(
                            ferryx_vfs::VfsErrorKind::AlreadyExists,
                            Some(path),
                            format!("{} already exists", path.display()),
                        );
                        self.ctx.ask_error(path, &error)?;
                        self.left.push(change.clone());
                    }
                    Err(_) => match fs::create_dir(path) {
                        Ok(()) => self.ctx.record_move_folder(path),
                        Err(e) => {
                            self.ctx.ask_error(path, &VfsError::io(&e, path))?;
                            self.left.push(change.clone());
                        }
                    },
                }
            }
            // Nothing brings back what was overwritten.
            Change::Overwritten { .. } | Change::Created { .. } | Change::Trashed { .. } => {}
        }
        self.ctx.item_done();
        Ok(())
    }

    /// The item at `to` goes back to `from`.
    fn move_back(
        &mut self,
        from: &Path,
        to: &Path,
        identity: Option<FileIdentity>,
        change: &Change,
    ) -> Result<(), Abort> {
        self.ctx.set_current(to);
        let Some(identity) = self.checked_move_source(to, identity, change) else { return Ok(()) };
        if from.symlink_metadata().is_ok() {
            if self.vacated.contains(from) {
                // Another item of the step still stands there and leaves
                // later: wait aside under a temporary name.
                let parent = to.parent().filter(|p| !p.as_os_str().is_empty()).unwrap_or(Path::new("."));
                let mut builder = tempfile::Builder::new();
                builder.prefix(".ferryx-undo-");
                #[cfg(unix)]
                {
                    use std::os::unix::fs::PermissionsExt;
                    builder.permissions(fs::Permissions::from_mode(0o700));
                }
                let staging = builder.tempdir_in(parent);
                let stage = staging.and_then(|dir| {
                    let temp = dir.path().join("item");
                    if self.checked_move_source(to, Some(identity), change).is_none() {
                        return Ok(None);
                    }
                    rename_noreplace(to, &temp)?;
                    let _ = dir.keep();
                    Ok(Some(temp))
                });
                match stage {
                    Ok(Some(temp)) => {
                        self.vacated.remove(to);
                        self.staged.push(Staged {
                            temp,
                            from: from.to_path_buf(),
                            to: to.to_path_buf(),
                            identity: Some(identity),
                        });
                    }
                    Ok(None) => {}
                    Err(e) => {
                        self.ctx.ask_error(to, &VfsError::io(&e, to))?;
                        self.left.push(change.clone());
                    }
                }
                return Ok(());
            }
            let error = VfsError::new(
                ferryx_vfs::VfsErrorKind::AlreadyExists,
                Some(from),
                format!("{} already exists", from.display()),
            );
            self.ctx.ask_error(from, &error)?;
            self.left.push(change.clone());
            return Ok(());
        }
        self.make_parents(from);
        let same_device = ferryx_vfs::native::device_of(to).is_some()
            && ferryx_vfs::native::device_of(to)
                == ferryx_vfs::native::device_of(from.parent().unwrap_or(from));
        if same_device {
            loop {
                if self.checked_move_source(to, Some(identity), change).is_none() {
                    return Ok(());
                }
                match rename_noreplace(to, from) {
                    Ok(()) => {
                        self.vacated.remove(to);
                        self.ctx.record(Change::Moved {
                            from: to.to_path_buf(),
                            to: from.to_path_buf(),
                            identity: Some(identity),
                        });
                        return Ok(());
                    }
                    Err(e) => {
                        if !self.ctx.ask_error(to, &VfsError::io(&e, to))? {
                            self.left.push(change.clone());
                            return Ok(());
                        }
                    }
                }
            }
        }
        // Across volumes: the operations' own move (a copy, then a delete),
        // which records itself.
        let options =
            OpOptions { conflicts: ConflictPolicy::Skip, preserve_attributes: true, ..Default::default() };
        match copy::move_across_volumes(self.ctx, to, from, &options, identity) {
            Ok(true) => {
                self.vacated.remove(to);
            }
            Ok(false) => self.left.push(change.clone()),
            Err(abort) => {
                self.left.push(change.clone());
                return Err(abort);
            }
        }
        Ok(())
    }

    fn checked_move_source(
        &mut self,
        path: &Path,
        identity: Option<FileIdentity>,
        change: &Change,
    ) -> Option<FileIdentity> {
        match self.verify_source(path, identity) {
            Ok(identity) => Some(identity),
            Err(IssueKind::Missing) => None,
            Err(_) => {
                self.left.push(change.clone());
                None
            }
        }
    }

    fn verify_source(
        &mut self,
        path: &Path,
        identity: Option<FileIdentity>,
    ) -> Result<FileIdentity, IssueKind> {
        matching_identity(path, identity).inspect_err(|issue| {
            self.vacated.remove(path);
            let message = if *issue == IssueKind::Missing {
                format!("{} no longer exists", path.display())
            } else {
                format!("the recorded item at {} was replaced or could not be verified", path.display())
            };
            self.ctx.record_error(path, message);
        })
    }

    /// Makes the missing folders above `path`, on record so that the walk
    /// back removes them again.
    fn make_parents(&self, path: &Path) {
        let Some(parent) = path.parent() else { return };
        let missing: Vec<_> =
            parent.ancestors().take_while(|a| !a.as_os_str().is_empty() && !a.exists()).collect();
        for path in missing.into_iter().rev() {
            if fs::create_dir(path).is_ok() {
                self.ctx.record_move_folder(path);
            } else if !path.is_dir() {
                break;
            }
        }
    }

    /// The items set aside go to their places.
    fn land_staged(&mut self) {
        for staged in std::mem::take(&mut self.staged) {
            let parent = staged.temp.parent().unwrap();
            if matching_identity(&staged.temp, staged.identity).is_err() {
                self.ctx.record_error(&staged.temp, "the staged item could not be verified".into());
                let _ = fs::remove_dir(parent);
                continue;
            }
            match rename_noreplace(&staged.temp, &staged.from) {
                Ok(()) => self.ctx.record(Change::Moved {
                    from: staged.to,
                    to: staged.from,
                    identity: staged.identity,
                }),
                Err(error) => {
                    let mut to = staged.to;
                    if matching_identity(&staged.temp, staged.identity).is_ok()
                        && rename_noreplace(&staged.temp, &to).is_ok()
                    {
                        self.ctx.record_error(&staged.from, VfsError::io(&error, &staged.from).message);
                    } else {
                        to = staged.temp.clone();
                        self.ctx
                            .record_error(&staged.from, format!("{error} (item left at {})", to.display()));
                    }
                    self.left.push(Change::Moved { from: staged.from, to, identity: staged.identity });
                }
            }
            let _ = fs::remove_dir(parent);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::journal::{Journal, StepKind};

    fn step(changes: Vec<Change>) -> Step {
        Step {
            id: 1,
            kind: StepKind::Rename,
            items: changes.len() as u64,
            first_name: "x".to_string(),
            changes,
            at_ms: 0,
            truncated: false,
        }
    }

    fn request() -> OpRequest {
        OpRequest {
            kind: OpKind::Undo,
            sources: Vec::new(),
            archive: None,
            destination: None,
            new_name: None,
            options: OpOptions::default(),
        }
    }

    fn walk(step: &Step) -> (OpContext, Result<(), Abort>) {
        let ctx = OpContext::detached(&request());
        let outcome = run(&ctx, step);
        (ctx, outcome)
    }

    fn moved(from: &Path, to: &Path) -> Change {
        Change::moved(from, to)
    }

    #[test]
    fn a_replacement_folder_blocks_undo_and_is_not_vacated() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("created");
        fs::create_dir(&path).unwrap();
        let created = Change::created(&path);
        fs::rename(&path, dir.path().join("original")).unwrap();
        fs::create_dir(&path).unwrap();

        let checked = check(&step(vec![created.clone()]));
        assert_eq!(checked.doable, 0);
        assert_eq!(checked.issues, [Issue { kind: IssueKind::Replaced, path: path.clone() }]);

        let moved_to = dir.path().join("other");
        fs::write(&moved_to, b"other").unwrap();
        let checked = check(&step(vec![moved(&path, &moved_to), created]));
        assert_eq!(checked.doable, 0);
        assert_eq!(checked.issues[0].kind, IssueKind::Occupied);
    }

    #[test]
    fn a_replacement_after_preview_is_never_trashed() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("created");
        fs::create_dir(&path).unwrap();
        let s = step(vec![Change::created(&path)]);
        assert!(check(&s).issues.is_empty());

        fs::rename(&path, dir.path().join("original")).unwrap();
        fs::create_dir(&path).unwrap();
        fs::write(path.join("child"), b"replacement").unwrap();

        let (ctx, outcome) = walk(&s);
        outcome.unwrap();
        assert_eq!(fs::read(path.join("child")).unwrap(), b"replacement");
        let progress = ctx.snapshot();
        assert_eq!(progress.errors.len(), 1);
        assert_eq!(progress.items_done, 1);
        assert!(ctx.recorded().is_empty());
        assert_eq!(ctx.recorded_left(), s.changes);
    }

    #[test]
    fn aborting_a_batch_keeps_every_receipt_and_only_retries_failures() {
        let ctx = OpContext::answering(&request(), Answer::Abort);
        let mut walk = Walk { ctx: &ctx, vacated: HashSet::new(), staged: Vec::new(), left: Vec::new() };
        let receipt = TrashReceipt { original: "b".into(), token: Some("id".into()), time_deleted: 0 };
        let items = ["a", "b", "c"].map(|name| Change::created(Path::new(name)));
        let failures = record_trashed(
            &ctx,
            vec![
                Some(Err(VfsError::unsupported("a"))),
                Some(Ok(receipt.clone())),
                Some(Err(VfsError::unsupported("c"))),
            ],
        );
        let outcome = walk.retry_batch(&items.each_ref(), failures, [false; TRASH_BATCH]);
        assert_eq!(outcome, Err(Abort::Stopped));
        assert_eq!(ctx.recorded(), [Change::Trashed { receipt }]);
        assert_eq!(ctx.snapshot().items_done, 1);
        assert_eq!(walk.left, [items[0].clone(), items[2].clone()]);
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn aborting_put_back_records_later_restores_for_redo() {
        // macOS receipt tokens are paths. Keep both ends in a temporary
        // folder so this test never uses the system Trash.
        let dir = tempfile::tempdir().unwrap();
        let trashed = |name: &str| {
            let token = dir.path().join(format!("{name}.trashed"));
            fs::write(&token, b"original").unwrap();
            Change::Trashed {
                receipt: TrashReceipt {
                    original: dir.path().join(name),
                    token: Some(token.to_string_lossy().into_owned()),
                    time_deleted: 0,
                },
            }
        };
        let blocked = trashed("a");
        let s = step(vec![trashed("b"), blocked.clone()]);
        fs::write(dir.path().join("a"), b"new").unwrap();

        let ctx = OpContext::answering(&request(), Answer::Abort);
        assert_eq!(run(&ctx, &s), Err(Abort::Stopped));
        assert_eq!(fs::read(dir.path().join("a")).unwrap(), b"new");
        assert_eq!(fs::read(dir.path().join("b")).unwrap(), b"original");
        assert_eq!(ctx.recorded_left(), [blocked]);
        assert_eq!(ctx.recorded(), [Change::created(&dir.path().join("b"))]);
    }

    #[test]
    fn retry_checks_the_created_file_again() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("created");
        fs::write(&path, b"original").unwrap();
        let created = Change::created(&path);
        fs::rename(&path, dir.path().join("original")).unwrap();
        fs::write(&path, b"replaced").unwrap();

        let ctx = OpContext::answering(&request(), Answer::Retry);
        let mut walk = Walk { ctx: &ctx, vacated: HashSet::new(), staged: Vec::new(), left: Vec::new() };
        walk.retry_batch(&[&created], vec![(0, Some(VfsError::unsupported("busy")))], [false; TRASH_BATCH])
            .unwrap();
        assert_eq!(fs::read(&path).unwrap(), b"replaced");
        assert!(ctx.recorded().is_empty());
        assert_eq!(walk.left, [created]);
    }

    #[test]
    fn a_move_goes_back_and_the_inverse_goes_forward() {
        let dir = tempfile::tempdir().unwrap();
        let a = dir.path().join("a.txt");
        let b = dir.path().join("sub/b.txt");
        fs::create_dir_all(b.parent().unwrap()).unwrap();
        fs::write(&b, b"x").unwrap();
        let s = step(vec![moved(&a, &b)]);
        let checked = check(&s);
        assert_eq!((checked.doable, checked.total), (1, 1));
        assert!(checked.issues.is_empty());
        let (ctx, outcome) = walk(&s);
        outcome.unwrap();
        assert!(a.exists() && !b.exists());
        let inverse = step(ctx.recorded());
        assert_eq!(inverse.changes, vec![moved(&b, &a)]);
        // Redo walks the inverse.
        let (_, outcome) = walk(&inverse);
        outcome.unwrap();
        assert!(!a.exists() && b.exists());
    }

    #[test]
    fn swapped_names_go_back_through_a_temporary_name() {
        let dir = tempfile::tempdir().unwrap();
        let a = dir.path().join("a");
        let b = dir.path().join("b");
        let c = dir.path().join("c");
        // Renamed a → b, b → c (a shift), and c → a.
        fs::write(&a, b"was c").unwrap();
        fs::write(&b, b"was a").unwrap();
        fs::write(&c, b"was b").unwrap();
        let s = step(vec![moved(&a, &b), moved(&b, &c), moved(&c, &a)]);
        assert!(check(&s).issues.is_empty());
        let (ctx, outcome) = walk(&s);
        outcome.unwrap();
        assert_eq!(fs::read(&a).unwrap(), b"was a");
        assert_eq!(fs::read(&b).unwrap(), b"was b");
        assert_eq!(fs::read(&c).unwrap(), b"was c");
        assert_eq!(fs::read_dir(dir.path()).unwrap().count(), 3);
        assert!(ctx.recorded_left().is_empty());
        assert_eq!(ctx.recorded().len(), 3);
    }

    #[test]
    fn a_taken_place_is_reported_and_left() {
        let dir = tempfile::tempdir().unwrap();
        let a = dir.path().join("a");
        let b = dir.path().join("b");
        fs::write(&a, b"someone else").unwrap();
        fs::write(&b, b"moved").unwrap();
        let s = step(vec![moved(&a, &b)]);
        let checked = check(&s);
        assert_eq!(checked.doable, 0);
        assert_eq!(checked.issues, vec![Issue { kind: IssueKind::Occupied, path: a.clone() }]);
        let (ctx, outcome) = walk(&s);
        outcome.unwrap();
        assert_eq!(fs::read(&a).unwrap(), b"someone else");
        assert!(b.exists());
        assert_eq!(ctx.recorded_left(), vec![moved(&a, &b)]);
        assert!(!ctx.snapshot().errors.is_empty());
    }

    #[test]
    fn a_missing_item_is_reported_and_dropped() {
        let dir = tempfile::tempdir().unwrap();
        let created = dir.path().join("created");
        fs::create_dir(&created).unwrap();
        let s = step(vec![moved(&dir.path().join("a"), &dir.path().join("gone")), Change::created(&created)]);
        fs::remove_dir(&created).unwrap();
        let checked = check(&s);
        assert_eq!(checked.issues.len(), 2);
        assert!(checked.issues.iter().all(|issue| issue.kind == IssueKind::Missing));
        let (ctx, outcome) = walk(&s);
        outcome.unwrap();
        assert!(ctx.recorded().is_empty());
        assert!(ctx.recorded_left().is_empty());
    }

    #[test]
    fn a_moved_item_goes_back_into_a_folder_made_again() {
        let dir = tempfile::tempdir().unwrap();
        let from = dir.path().join("gone/deeper/a");
        let to = dir.path().join("a");
        fs::write(&to, b"a").unwrap();
        let s = step(vec![moved(&from, &to)]);
        let (ctx, outcome) = walk(&s);
        outcome.unwrap();
        assert!(from.exists());
        // The folders made on the way are on record before the move, so a
        // redo moves the item out first and only removes empty folders.
        let recorded = ctx.recorded();
        assert!(
            matches!(&recorded[0], Change::MoveFolderCreated { path, .. } if path == &dir.path().join("gone"))
        );
        assert!(
            matches!(&recorded[1], Change::MoveFolderCreated { path, .. } if path == &dir.path().join("gone/deeper"))
        );
        assert_eq!(recorded[2], moved(&to, &from));
    }

    #[test]
    fn overwritten_and_changed_items_are_warnings() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("f");
        fs::write(&file, b"1").unwrap();
        let s = step(vec![Change::Overwritten { path: dir.path().join("o") }, Change::created(&file)]);
        fs::write(&file, b"edited").unwrap();
        let checked = check(&s);
        assert_eq!((checked.doable, checked.total), (1, 1));
        let kinds: Vec<IssueKind> = checked.issues.iter().map(|i| i.kind).collect();
        assert_eq!(kinds, vec![IssueKind::Lost, IssueKind::Changed]);
        assert!(kinds.iter().all(|k| !k.blocks()));
    }

    #[test]
    fn a_removed_folder_is_made_again() {
        let dir = tempfile::tempdir().unwrap();
        let folder = dir.path().join("emptied");
        let s = step(vec![Change::FolderRemoved { path: folder.clone() }]);
        let (ctx, outcome) = walk(&s);
        outcome.unwrap();
        assert!(folder.is_dir());
        assert!(matches!(&ctx.recorded()[0], Change::MoveFolderCreated { path, .. } if path == &folder));
    }

    #[test]
    fn a_truncated_step_cannot_be_walked() {
        let mut s = step(vec![]);
        s.truncated = true;
        assert_eq!(check(&s).issues[0].kind, IssueKind::Truncated);
        let (_, outcome) = walk(&s);
        assert_eq!(outcome, Err(Abort::Stopped));
    }

    #[test]
    fn start_takes_the_step_off_its_stack() {
        let runner = Runner::new();
        let journal: &Journal = runner.journal();
        let dir = tempfile::tempdir().unwrap();
        let a = dir.path().join("a");
        let b = dir.path().join("b");
        fs::write(&b, b"b").unwrap();
        let id = journal
            .record(crate::journal::StepRecord::for_paths(
                StepKind::Rename,
                std::slice::from_ref(&a),
                vec![moved(&a, &b)],
            ))
            .unwrap();
        assert!(start(&runner, Direction::Undo, id + 1).is_none());
        let op = start(&runner, Direction::Undo, id).unwrap();
        let started = std::time::Instant::now();
        while !runner.progress(op).unwrap().state.is_finished() {
            assert!(started.elapsed().as_secs() < 10);
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        assert!(a.exists());
        let summary = journal.summary();
        assert!(summary.undo.is_none());
        assert_eq!(summary.redo.unwrap().kind, StepKind::Rename);
    }
}
