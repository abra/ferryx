import 'package:domain_models/domain_models.dart';
import 'package:equatable/equatable.dart';

enum PanelSearchFilter {
  modified,
  size,
  content,
  filesOnly,
  regex,
  hidden,
  spotlight,
}

/// A virtual tab's query and progress; rows remain ordinary FileEntry values
/// with a path relative to the query root as their identity.
class PanelSearchState extends Equatable {
  const PanelSearchState({
    required this.request,
    required this.generation,
    this.label,
    this.running = true,
    this.scanned = 0,
    this.capped = false,
  });
  final FindRequest request;
  final String? label;
  final int generation;
  final bool running;
  final int scanned;
  final bool capped;

  /// The first two conditions get priority in the bar. Content and size
  /// already exclude folders, so a files-only toggle would do nothing there.
  List<PanelSearchFilter> get filters => [
    if (request.modifiedWithinDays != null) PanelSearchFilter.modified,
    if (request.size != null) PanelSearchFilter.size,
    if (request.content != null) PanelSearchFilter.content,
    if (!request.includeFolders &&
        request.content == null &&
        request.size == null)
      PanelSearchFilter.filesOnly,
    if (request.nameIsRegex && request.name.isNotEmpty) PanelSearchFilter.regex,
    if (request.includeHidden) PanelSearchFilter.hidden,
    if (request.useSpotlight) PanelSearchFilter.spotlight,
  ];

  FindRequest without(PanelSearchFilter filter) => FindRequest(
    root: request.root,
    name: request.name,
    nameIsRegex: request.nameIsRegex && filter != PanelSearchFilter.regex,
    content: filter == PanelSearchFilter.content ? null : request.content,
    size: filter == PanelSearchFilter.size ? null : request.size,
    includeHidden: request.includeHidden && filter != PanelSearchFilter.hidden,
    includeFolders:
        request.includeFolders || filter == PanelSearchFilter.filesOnly,
    useSpotlight: request.useSpotlight && filter != PanelSearchFilter.spotlight,
    modifiedWithinDays: filter == PanelSearchFilter.modified
        ? null
        : request.modifiedWithinDays,
  );

  PanelSearchState copyWith({bool? running, int? scanned, bool? capped}) =>
      PanelSearchState(
        request: request,
        generation: generation,
        label: label,
        running: running ?? this.running,
        scanned: scanned ?? this.scanned,
        capped: capped ?? this.capped,
      );
  @override
  List<Object?> get props => [
    request,
    generation,
    label,
    running,
    scanned,
    capped,
  ];
}
