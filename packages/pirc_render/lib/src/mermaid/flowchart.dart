import 'diagram_colors.dart';
import 'parse_debug.dart';
import '../render_l10n.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html;
import 'flow_shapes.dart';
import 'state_style.dart';

export 'flow_shapes.dart' show MermaidFlowNodeShape;

enum MermaidFlowLineStyle { solid, dotted, thick }

enum MermaidFlowMarker { none, arrow, circle, cross }

@immutable
class MermaidFlowNodeStyle {
  const MermaidFlowNodeStyle({
    this.fill,
    this.stroke,
    this.color,
    this.strokeWidth,
  });
  final Color? fill, stroke, color;
  final double? strokeWidth;
  MermaidFlowNodeStyle merge(MermaidFlowNodeStyle other) =>
      MermaidFlowNodeStyle(
        fill: other.fill ?? fill,
        stroke: other.stroke ?? stroke,
        color: other.color ?? color,
        strokeWidth: other.strokeWidth ?? strokeWidth,
      );
}

class MermaidFlowNode {
  const MermaidFlowNode(
    this.id,
    this.label,
    this.shape, {
    this.style = const MermaidFlowNodeStyle(),
    this.group,
  });
  final String id, label;
  final MermaidFlowNodeShape shape;
  final MermaidFlowNodeStyle style;

  /// The id of the subgraph it stands in.
  final String? group;
}

/// A `subgraph`: a frame around nodes and other subgraphs.
class MermaidFlowGroup {
  const MermaidFlowGroup(
    this.id,
    this.label, {
    this.parent,
    this.direction,
    this.style = const MermaidFlowNodeStyle(),
  });
  final String id, label;
  final String? parent, direction;
  final MermaidFlowNodeStyle style;
}

class MermaidFlowEdge {
  const MermaidFlowEdge(
    this.from,
    this.to,
    this.label,
    this.lineStyle,
    this.startMarker,
    this.endMarker, {
    this.hidden = false,
  });
  final String from, to, label;

  /// `~~~` only places its nodes.
  final bool hidden;
  final MermaidFlowLineStyle lineStyle;
  final MermaidFlowMarker startMarker, endMarker;
}

class MermaidFlowchartGraph {
  MermaidFlowchartGraph(
    this.direction,
    Iterable<MermaidFlowNode> nodes,
    Iterable<MermaidFlowEdge> edges, {
    Iterable<MermaidFlowGroup> groups = const [],
  }) : nodes = List.unmodifiable(nodes),
       edges = List.unmodifiable(edges),
       groups = List.unmodifiable(groups);
  final List<MermaidFlowGroup> groups;
  final String direction;
  final List<MermaidFlowNode> nodes;
  final List<MermaidFlowEdge> edges;
}

/// Synchronous parser for a documented Mermaid flowchart subset. Unsupported
/// directives and syntax throw FormatException so callers can show source.
MermaidFlowchartGraph parseNativeMermaidFlowchart(String source) {
  debugNotifyMermaidParse();
  final statements = _statements(source);
  if (statements.isEmpty) {
    throw FormatException(tr("Missing flowchart header."));
  }
  final header = RegExp(
    r'^(?:flowchart|graph)(?:-elk)?(?:\s+(TD|TB|LR|BT|RL))?$',
    caseSensitive: false,
  ).firstMatch(statements.first);
  if (header == null) {
    throw FormatException(
      tr("Expected graph/flowchart and a direction (TD, TB, LR, BT, or RL)."),
    );
  }
  final direction = _direction(header.group(1) ?? 'TB');
  final nodes = <String, MermaidFlowNode>{};
  final edges = <MermaidFlowEdge>[];
  final classDefinitions = <String, MermaidFlowNodeStyle>{};
  final assignedClasses = <String, List<String>>{};
  final nodeStyles = <String, MermaidFlowNodeStyle>{};
  final groups = <String, MermaidFlowGroup>{};
  final open = <String>[];
  final groupOf = <String, String>{};
  void assign(String id, String name) {
    assignedClasses.putIfAbsent(id, () => <String>[]).add(name);
  }

  void add(_Node n, _Cursor cursor) {
    final old = nodes[n.id];
    if (old == null || n.explicit) {
      nodes[n.id] = MermaidFlowNode(n.id, n.label, n.shape);
    }
    if (open.isNotEmpty) groupOf.putIfAbsent(n.id, () => open.last);
    cursor.ws();
    if (cursor.s.startsWith(':::', cursor.i)) {
      cursor.i += 3;
      final start = cursor.i;
      while (!cursor.end &&
          RegExp(r'[A-Za-z0-9_-]').hasMatch(cursor.s[cursor.i])) {
        if (cursor.s[cursor.i] == '-' &&
            cursor.i + 1 < cursor.s.length &&
            ['-', '.', '>'].contains(cursor.s[cursor.i + 1])) {
          break;
        }
        cursor.i++;
      }
      final name = cursor.s.substring(start, cursor.i);
      if (name.isEmpty) {
        throw FormatException(tr("Expected Mermaid class name"));
      }
      assign(n.id, name);
    }
    if (nodes.length > 500) {
      throw FormatException(tr("Native flowcharts support at most 500 nodes."));
    }
  }

  for (var line = 1; line < statements.length; line++) {
    final text = statements[line].trim();
    final definition = RegExp(r'^classDef\s+([^\s]+)\s+(.+)$').firstMatch(text);
    if (definition != null) {
      final style = _parseFlowStyle(definition.group(2)!);
      for (final name in _styleNames(definition.group(1)!)) {
        classDefinitions[name] =
            (classDefinitions[name] ?? const MermaidFlowNodeStyle()).merge(
              style,
            );
      }
      continue;
    }
    final assignment = RegExp(
      r'^class\s+([^\s]+)\s+([^\s]+)$',
    ).firstMatch(text);
    if (assignment != null) {
      for (final id in _styleNames(assignment.group(1)!)) {
        for (final name in _styleNames(assignment.group(2)!)) {
          assign(id, name);
        }
      }
      continue;
    }
    final styled = RegExp(r'^style\s+([^\s]+)\s+(.+)$').firstMatch(text);
    if (styled != null) {
      final style = _parseFlowStyle(styled.group(2)!);
      for (final id in _styleNames(styled.group(1)!)) {
        nodeStyles[id] = (nodeStyles[id] ?? const MermaidFlowNodeStyle()).merge(
          style,
        );
      }
      continue;
    }
    final group = RegExp(
      r'^subgraph(?:\s+(.+))?$',
      dotAll: true,
    ).firstMatch(text);
    if (group != null) {
      final heading = (group.group(1) ?? '').trim();
      final named = RegExp(
        r'^([^\s\["]+)\s*\[(.+)\]$',
        dotAll: true,
      ).firstMatch(heading);
      final label = _plainLabel(named?.group(2) ?? heading);
      var id = named?.group(1) ?? label;
      if (id.isEmpty || groups.containsKey(id)) id = '$id#${groups.length}';
      if (groups.length >= 100) {
        throw FormatException(
          tr("Native flowcharts support at most 500 nodes."),
        );
      }
      groups[id] = MermaidFlowGroup(id, label, parent: open.lastOrNull);
      open.add(id);
      continue;
    }
    if (text == 'end' && open.isNotEmpty) {
      open.removeLast();
      continue;
    }
    final turned = RegExp(
      r'^direction\s+(TD|TB|LR|BT|RL)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (turned != null) {
      if (open.isNotEmpty) {
        final old = groups[open.last]!;
        groups[old.id] = MermaidFlowGroup(
          old.id,
          old.label,
          parent: old.parent,
          direction: _direction(turned.group(1)!),
        );
      }
      continue;
    }
    // What these say has no place in a still picture.
    if (RegExp(
      r'^(linkStyle|click|href|accTitle|accDescr)(?:[\s:{]|$)',
    ).hasMatch(text)) {
      continue;
    }
    if (RegExp(
      r'^(subgraph|title|flowchart-v)(?:\s|$)',
      caseSensitive: false,
    ).hasMatch(text)) {
      throw FormatException(
        tr(
          "This Mermaid statement is not supported by the native flowchart renderer.",
        ),
      );
    }
    final c = _Cursor(text);
    List<String> row() {
      final ids = <String>[];
      while (true) {
        final node = _node(c);
        add(node, c);
        ids.add(node.id);
        c.ws();
        if (c.end || c.s[c.i] != '&') return ids;
        c.i++;
      }
    }

    var from = row();
    while (true) {
      c.ws();
      if (c.end) break;
      final link = _edge(c);
      c.ws();
      if (c.end) {
        throw FormatException(tr("Mermaid edge has no destination node."));
      }
      final to = row();
      for (final a in from) {
        for (final b in to) {
          edges.add(
            MermaidFlowEdge(
              a,
              b,
              link.label,
              link.style,
              link.start,
              link.end,
              hidden: link.hidden,
            ),
          );
        }
      }
      from = to;
    }
  }
  if (edges.length > 500) {
    throw FormatException(tr("Native flowcharts support at most 500 edges."));
  }
  // A subgraph named inside a later one stands in it.
  String? parentOf(String id) {
    final parent = groups[id]!.parent ?? groupOf[id];
    for (String? at = parent; at != null; at = groups[at]!.parent) {
      if (at == id) return null;
    }
    return parent;
  }

  MermaidFlowNodeStyle styleOf(String id, {bool node = true}) {
    var style = const MermaidFlowNodeStyle();
    for (final name in [if (node) 'default', ...?assignedClasses[id]]) {
      style = style.merge(
        classDefinitions[name] ?? const MermaidFlowNodeStyle(),
      );
    }
    return style.merge(nodeStyles[id] ?? const MermaidFlowNodeStyle());
  }

  return MermaidFlowchartGraph(
    direction,
    [
      // A subgraph is no node, though a connection may name it.
      for (final node in nodes.values)
        if (!groups.containsKey(node.id))
          MermaidFlowNode(
            node.id,
            node.label,
            node.shape,
            style: styleOf(node.id),
            group: groupOf[node.id],
          ),
    ],
    edges,
    groups: [
      for (final group in groups.values)
        MermaidFlowGroup(
          group.id,
          group.label,
          parent: parentOf(group.id),
          direction: group.direction,
          style: styleOf(group.id, node: false),
        ),
    ],
  );
}

String _direction(String name) {
  final direction = name.toUpperCase();
  return direction == 'TD' ? 'TB' : direction;
}

List<String> _styleNames(String source) {
  final names = source.split(',');
  if (names.any((name) => !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(name))) {
    throw FormatException(tr("Unsupported Mermaid style target or class name"));
  }
  return names;
}

MermaidFlowNodeStyle _parseFlowStyle(String source) {
  final entries = <String>[];
  var start = 0, depth = 0;
  for (var i = 0; i < source.length; i++) {
    if (source[i] == '(') depth++;
    if (source[i] == ')') depth--;
    if (depth < 0) throw FormatException(tr("Invalid Mermaid style"));
    if (source[i] == ',' && depth == 0) {
      entries.add(source.substring(start, i));
      start = i + 1;
    }
  }
  if (depth != 0) throw FormatException(tr("Invalid Mermaid style"));
  entries.add(source.substring(start));
  var result = const MermaidFlowNodeStyle();
  for (final entry in entries) {
    final separator = entry.indexOf(':');
    if (separator < 1) {
      throw FormatException(tr("Expected Mermaid style property"));
    }
    final name = entry.substring(0, separator).trim();
    final value = entry.substring(separator + 1).trim();
    if (name == 'fill' || name == 'stroke' || name == 'color') {
      final color = value == 'none' && name != 'color'
          ? const Color(0x00000000)
          : parseNativeMermaidStateColor(value);
      if (color == null) continue;
      result = result.merge(
        MermaidFlowNodeStyle(
          fill: name == 'fill' ? color : null,
          stroke: name == 'stroke' ? color : null,
          color: name == 'color' ? color : null,
        ),
      );
    } else if (name == 'stroke-width') {
      final match = RegExp(r'^(\d+(?:\.\d*)?|\.\d+)(?:px)?$').firstMatch(value);
      final width = match == null ? null : double.tryParse(match.group(1)!);
      if (width == null || !width.isFinite) continue;
      result = result.merge(MermaidFlowNodeStyle(strokeWidth: width));
    }
  }
  return result;
}

class MermaidFlowchartNodeLayout {
  const MermaidFlowchartNodeLayout(this.node, this.bounds);
  final MermaidFlowNode node;
  final Rect bounds;
}

class MermaidFlowchartEdgeLayout {
  const MermaidFlowchartEdgeLayout(this.edge, this.path, this.labelCenter);
  final MermaidFlowEdge edge;
  final Path path;
  final Offset labelCenter;
}

class MermaidFlowchartGroupLayout {
  const MermaidFlowchartGroupLayout(this.group, this.bounds);
  final MermaidFlowGroup group;
  final Rect bounds;
}

class MermaidFlowchartLayout {
  MermaidFlowchartLayout(
    this.size,
    Iterable<MermaidFlowchartNodeLayout> nodes,
    Iterable<MermaidFlowchartEdgeLayout> edges, {
    Iterable<MermaidFlowchartGroupLayout> groups = const [],
  }) : nodes = List.unmodifiable(nodes),
       edges = List.unmodifiable(edges),
       groups = List.unmodifiable(groups);

  /// The outer ones first.
  final List<MermaidFlowchartGroupLayout> groups;
  final Size size;
  final List<MermaidFlowchartNodeLayout> nodes;
  final List<MermaidFlowchartEdgeLayout> edges;
}

/// Directed layered layout. Strongly connected components are condensed first,
/// so cycles remain finite and their feedback edges can use an outer track.
MermaidFlowchartLayout layoutNativeMermaidFlowchart(
  MermaidFlowchartGraph graph, {
  String? fontFamily,
  Map<String, Size>? nodeSizes,
  Size Function(String)? measureEdgeLabel,
  double nodeSpacing = 50,
  double rankSpacing = 50,
  double diagramPadding = 8,
}) {
  if (graph.nodes.isEmpty) {
    return MermaidFlowchartLayout(const Size(16, 16), const [], const []);
  }
  if (graph.groups.isNotEmpty) {
    return _layoutGroups(
      graph,
      fontFamily,
      nodeSpacing: nodeSpacing,
      rankSpacing: rankSpacing,
      diagramPadding: diagramPadding,
    );
  }
  final ids = graph.nodes.map((n) => n.id).toList();
  final adjacency = <String, List<String>>{for (final id in ids) id: []};
  for (final e in graph.edges) {
    adjacency[e.from]!.add(e.to);
  }
  final components = _scc(ids, adjacency);
  // A loop starts where the author did.
  final written = {for (final (i, id) in ids.indexed) id: i};
  for (final component in components) {
    component.sort((a, b) => written[a]!.compareTo(written[b]!));
  }
  final componentOf = <String, int>{};
  for (var i = 0; i < components.length; i++) {
    for (final id in components[i]) {
      componentOf[id] = i;
    }
  }
  final dag = List.generate(components.length, (_) => <int>{});
  final indegree = List.filled(components.length, 0);
  for (final e in graph.edges) {
    final a = componentOf[e.from]!, b = componentOf[e.to]!;
    if (a != b && dag[a].add(b)) indegree[b]++;
  }
  final local = <String, int>{};
  final heights = <int>[];
  for (var i = 0; i < components.length; i++) {
    final root = components[i].first;
    final q = <String>[root];
    local[root] = 0;
    for (var k = 0; k < q.length; k++) {
      for (final n in adjacency[q[k]]!) {
        if (componentOf[n] == i && !local.containsKey(n)) {
          local[n] = local[q[k]]! + 1;
          q.add(n);
        }
      }
    }
    var maxRank = 0;
    for (final id in components[i]) {
      local.putIfAbsent(id, () => 0);
      maxRank = math.max(maxRank, local[id]!).toInt();
    }
    heights.add(maxRank + 1);
  }
  final ready = <int>[
    for (var i = 0; i < indegree.length; i++)
      if (indegree[i] == 0) i,
  ];
  final base = List.filled(components.length, 0);
  for (var k = 0; k < ready.length; k++) {
    final a = ready[k];
    for (final b in dag[a]) {
      base[b] = math.max(base[b], base[a] + heights[a]).toInt();
      if (--indegree[b] == 0) ready.add(b);
    }
  }
  final rank = <String, int>{
    for (final id in ids) id: base[componentOf[id]!] + local[id]!,
  };
  final layers = <int, List<String>>{};
  for (final id in ids) {
    (layers[rank[id]!] ??= <String>[]).add(id);
  }

  final sizes = <String, Size>{
    for (final n in graph.nodes)
      n.id: nodeSizes?[n.id] ?? _measure(n, fontFamily),
  };
  // A connection over several ranks has a place of its own in each of them,
  // so that it does not run through the nodes there.
  final places = <int, List<String>>{};
  final steps = <(String, String)>[];
  for (var i = 0; i < graph.edges.length; i++) {
    final edge = graph.edges[i];
    final first = rank[edge.from]!, last = rank[edge.to]!;
    if (last <= first) continue;
    var previous = edge.from;
    for (var r = first + 1; r < last; r++) {
      final place = '\u0000$i:$r';
      (places[i] ??= <String>[]).add(place);
      (layers[r] ??= <String>[]).add(place);
      sizes[place] = Size.zero;
      steps.add((previous, place));
      previous = place;
    }
    steps.add((previous, edge.to));
  }
  _untangle(layers, steps);
  final ranks = layers.keys.toList()..sort();
  final vertical = graph.direction != 'LR' && graph.direction != 'RL';
  final depthSizes = <int, double>{}, crossSizes = <int, double>{};
  var crossMax = 0.0;
  for (final r in ranks) {
    final group = layers[r]!;
    var depth = 0.0, cross = 0.0;
    for (final id in group) {
      final size = sizes[id]!;
      depth = math.max(depth, vertical ? size.height : size.width).toDouble();
      cross += vertical ? size.width : size.height;
    }
    cross += nodeSpacing * (group.length - 1);
    depthSizes[r] = depth;
    crossSizes[r] = cross;
    crossMax = math.max(crossMax, cross).toDouble();
  }
  final backEdges = graph.edges
      .where((e) => rank[e.to]! <= rank[e.from]!)
      .toList();
  final lanePad = backEdges.isEmpty
      ? 0.0
      : 20.0 + math.min(backEdges.length, 8) * 7.0;
  final margin = diagramPadding;
  final crossExtent = crossMax + 2 * (margin + lanePad);
  var depthExtent = margin * 2;
  final maxRank = ranks.isEmpty ? 0 : ranks.last;
  final offsets = List<double>.filled(maxRank + 1, 0);
  var cursor = margin;
  for (var r = 0; r <= maxRank; r++) {
    final depth = depthSizes[r] ?? 0;
    offsets[r] = cursor + depth / 2;
    var labelDepth = 0.0;
    for (final edge in graph.edges.where(
      (e) => rank[e.from] == r && rank[e.to]! > r && e.label.isNotEmpty,
    )) {
      Size labelSize;
      if (measureEdgeLabel != null) {
        labelSize = measureEdgeLabel(edge.label);
      } else {
        final label = _text(edge.label, Colors.black, fontFamily)..layout();
        labelSize = label.size;
        label.dispose();
      }
      labelDepth = math.max(
        labelDepth,
        vertical ? labelSize.height : labelSize.width,
      );
    }
    cursor += depth + rankSpacing + labelDepth;
    depthExtent += depth + rankSpacing + labelDepth;
  }
  if (ranks.isNotEmpty) depthExtent -= rankSpacing;

  final byId = {for (final node in graph.nodes) node.id: node};
  final centers = <String, Offset>{};
  final nodeLayouts = <MermaidFlowchartNodeLayout>[];
  for (final r in ranks) {
    final group = layers[r]!;
    final total = crossSizes[r]!;
    var cross = margin + lanePad + (crossMax - total) / 2;
    for (final id in group) {
      final size = sizes[id]!;
      final crossSize = vertical ? size.width : size.height;
      final along = offsets[r], across = cross + crossSize / 2;
      final point = switch (graph.direction) {
        'LR' => Offset(along, across),
        'RL' => Offset(depthExtent - along, across),
        'BT' => Offset(across, depthExtent - along),
        _ => Offset(across, along),
      };
      centers[id] = point;
      if (!byId.containsKey(id)) {
        cross += crossSize + nodeSpacing;
        continue;
      }
      final rect = Rect.fromCenter(
        center: point,
        width: size.width,
        height: size.height,
      );
      nodeLayouts.add(MermaidFlowchartNodeLayout(byId[id]!, rect));
      cross += crossSize + nodeSpacing;
    }
  }
  // Align a singleton parent rank to its children's centers.
  for (final r in ranks.reversed) {
    final group = layers[r]!;
    if (group.length != 1) continue;
    final id = group.single;
    final children = graph.edges
        .where((e) => e.from == id && rank[e.to]! > r)
        .map((e) => centers[e.to]!)
        .toList();
    if (children.isEmpty) continue;
    final cross =
        children.fold(0.0, (sum, p) => sum + (vertical ? p.dx : p.dy)) /
        children.length;
    final previous = centers[id]!;
    final center = vertical
        ? Offset(cross, previous.dy)
        : Offset(previous.dx, cross);
    centers[id] = center;
    final index = nodeLayouts.indexWhere((n) => n.node.id == id);
    final old = nodeLayouts[index];
    nodeLayouts[index] = MermaidFlowchartNodeLayout(
      old.node,
      Rect.fromCenter(
        center: center,
        width: old.bounds.width,
        height: old.bounds.height,
      ),
    );
  }
  final edgeLayouts = <MermaidFlowchartEdgeLayout>[];
  for (var i = 0; i < graph.edges.length; i++) {
    final e = graph.edges[i];
    final from = nodeLayouts.firstWhere((n) => n.node.id == e.from);
    final to = nodeLayouts.firstWhere((n) => n.node.id == e.to);
    final back = rank[e.to]! <= rank[e.from]!;
    final track = margin + lanePad - 8 - (i % 8) * 7;
    final path = back
        ? _backPath(from.bounds, to.bounds, vertical, track, crossExtent)
        : _forwardPath(
            from.bounds,
            to.bounds,
            vertical,
            graph.direction,
            from.node.shape,
            to.node.shape,
            through: [
              for (final place in places[i] ?? const <String>[])
                centers[place]!,
            ],
          );
    final metric = path.computeMetrics().first;
    edgeLayouts.add(
      MermaidFlowchartEdgeLayout(
        e,
        path,
        back
            ? (metric.getTangentForOffset(metric.length / 2)?.position ??
                  centers[e.from]!)
            : _bendPoint(
                from.bounds,
                places[i] == null
                    ? to.bounds
                    : Rect.fromCenter(
                        center: centers[places[i]!.first]!,
                        width: vertical ? 0 : depthSizes[rank[e.from]! + 1]!,
                        height: vertical ? depthSizes[rank[e.from]! + 1]! : 0,
                      ),
                vertical,
                graph.direction,
              ),
      ),
    );
  }
  final horizontal = !vertical;
  return MermaidFlowchartLayout(
    horizontal
        ? Size(depthExtent, crossExtent)
        : Size(crossExtent, depthExtent),
    nodeLayouts,
    edgeLayouts,
  );
}

class NativeMermaidFlowchart extends StatelessWidget {
  const NativeMermaidFlowchart({
    super.key,
    this.parsed,
    required this.source,
    required this.dark,
  });
  final String source;

  /// [source] already parsed, when the caller had to.
  final MermaidFlowchartGraph? parsed;
  final bool dark;
  @override
  Widget build(BuildContext context) {
    RenderL10n.watch(context);
    final family = DefaultTextStyle.of(context).style.fontFamily;
    final graph = parsed ?? parseNativeMermaidFlowchart(source);
    final layout = layoutNativeMermaidFlowchart(graph, fontFamily: family);
    final description = StringBuffer('Flowchart, direction ');
    description.write(graph.direction);
    for (final group in graph.groups) {
      description.write('. Group: ');
      description.write(group.label);
    }
    for (final n in graph.nodes) {
      description.write('. Node: ');
      description.write(n.label);
    }
    for (final e in graph.edges) {
      description.write('. ');
      description.write(e.from);
      description.write(' to ');
      description.write(e.to);
      if (e.label.isNotEmpty) {
        description.write(', ');
        description.write(e.label);
      }
    }
    final chart = SizedBox(
      key: const ValueKey('native-mermaid-flowchart'),
      width: layout.size.width,
      height: layout.size.height,
      child: CustomPaint(painter: _Painter(layout, dark, source, family)),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final child =
            constraints.hasBoundedWidth &&
                constraints.maxWidth < layout.size.width
            ? FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.topLeft,
                child: chart,
              )
            : Align(alignment: Alignment.topCenter, child: chart);
        return Semantics(
          image: true,
          label: description.toString(),
          child: child,
        );
      },
    );
  }
}

class _Painter extends CustomPainter {
  const _Painter(this.layout, this.dark, this.source, this.family);
  final MermaidFlowchartLayout layout;
  final bool dark;
  final String source;
  final String? family;
  Color get line => DiagramColors.line(dark);
  Color get fill => DiagramColors.fill(dark);
  Color get border => DiagramColors.border(dark);
  Color get ink => DiagramColors.ink(dark);

  /// The colour of words on [style]: its own, or one that can be read on the
  /// ground the author chose for one theme only.
  Color _inkOn(MermaidFlowNodeStyle style) {
    if (style.color case final Color color) return color;
    final ground = style.fill;
    if (ground == null || ground.a < .5) return ink;
    return DiagramColors.ink(ground.computeLuminance() < .3);
  }

  @override
  void paint(Canvas c, Size size) {
    for (final item in layout.groups) {
      final style = item.group.style;
      final frame = RRect.fromRectAndRadius(
        item.bounds,
        const Radius.circular(12),
      );
      c
        ..drawRRect(
          frame,
          Paint()
            ..color = style.fill ?? fill.withValues(alpha: dark ? .35 : .45),
        )
        ..drawRRect(
          frame,
          Paint()
            ..color = style.stroke ?? border
            ..style = PaintingStyle.stroke
            ..strokeWidth = style.strokeWidth ?? 1,
        );
      // Beside the middle, where the connections come in.
      final heading = _text(item.group.label, _inkOn(style), family)..layout();
      heading.paint(c, item.bounds.topLeft + const Offset(_groupPad, 8));
      heading.dispose();
    }
    for (final item in layout.edges) {
      if (item.edge.hidden) continue;
      final p = Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = item.edge.lineStyle == MermaidFlowLineStyle.thick
            ? 3
            : 1;
      for (final metric in item.path.computeMetrics()) {
        final start = item.edge.startMarker == MermaidFlowMarker.circle
            ? 6.0
            : 0.0;
        final end =
            metric.length -
            (item.edge.endMarker == MermaidFlowMarker.circle ? 6 : 0);
        if (end <= start) continue;
        if (item.edge.lineStyle == MermaidFlowLineStyle.dotted) {
          for (double x = start; x < end; x += 8) {
            c.drawPath(metric.extractPath(x, math.min(x + 4, end)), p);
          }
        } else {
          c.drawPath(metric.extractPath(start, end), p);
        }
      }
      final m = item.path.computeMetrics().first;
      final endTangent = m.getTangentForOffset(m.length);
      if (endTangent != null) {
        _paintMarker(
          c,
          item.edge.endMarker,
          endTangent.position,
          endTangent.vector,
          p,
        );
      }
      final startTangent = m.getTangentForOffset(0);
      if (startTangent != null) {
        _paintMarker(
          c,
          item.edge.startMarker,
          startTangent.position,
          -startTangent.vector,
          p,
        );
      }
      if (item.edge.label.isNotEmpty) {
        final text = _text(item.edge.label, ink, family)..layout();
        final box = Rect.fromCenter(
          center: item.labelCenter,
          width: text.width,
          height: text.height,
        );
        c.drawRRect(
          RRect.fromRectAndRadius(
            box.inflate(2),
            Radius.circular(box.shortestSide / 2),
          ),
          Paint()..color = DiagramColors.label(dark),
        );
        text.paint(
          c,
          Offset(
            box.center.dx - text.width / 2,
            box.center.dy - text.height / 2,
          ),
        );
        text.dispose();
      }
    }
    for (final item in layout.nodes) {
      final r = item.bounds,
          f = Paint()..color = item.node.style.fill ?? fill,
          s = Paint()
            ..color = item.node.style.strokeWidth == 0
                ? const Color(0x00000000)
                : item.node.style.stroke ?? border
            ..style = PaintingStyle.stroke
            ..strokeWidth = item.node.style.strokeWidth ?? 1;
      final outline = item.node.shape.outline(r);
      c
        ..drawPath(outline, f)
        ..drawPath(outline, s);
      if (item.node.shape.inner(r) case final Path inner) c.drawPath(inner, s);
      final text = _text(item.node.label, _inkOn(item.node.style), family)
        ..layout();
      text.paint(
        c,
        Offset(r.center.dx - text.width / 2, r.center.dy - text.height / 2),
      );
      text.dispose();
    }
  }

  void _paintMarker(
    Canvas canvas,
    MermaidFlowMarker marker,
    Offset point,
    Offset direction,
    Paint stroke,
  ) {
    if (marker == MermaidFlowMarker.none || direction.distance == 0) return;
    final unit = direction / direction.distance;
    if (marker == MermaidFlowMarker.arrow) {
      final base = point - unit * 9;
      final normal = Offset(-unit.dy, unit.dx) * 4;
      canvas.drawPath(
        Path()
          ..moveTo(point.dx, point.dy)
          ..lineTo(base.dx + normal.dx, base.dy + normal.dy)
          ..lineTo(base.dx - normal.dx, base.dy - normal.dy)
          ..close(),
        Paint()..color = line,
      );
    } else if (marker == MermaidFlowMarker.circle) {
      canvas.drawCircle(
        point - unit * 3,
        3,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    } else if (marker == MermaidFlowMarker.cross) {
      final center = point - unit * 3;
      final normal = Offset(-unit.dy, unit.dx) * 3;
      canvas.drawLine(
        center - unit * 3 - normal,
        center + unit * 3 + normal,
        stroke,
      );
      canvas.drawLine(
        center - unit * 3 + normal,
        center + unit * 3 - normal,
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_Painter old) =>
      source != old.source || dark != old.dark || family != old.family;
}

class _Cursor {
  _Cursor(this.s);
  final String s;
  int i = 0;
  bool get end => i >= s.length;
  void ws() {
    while (!end && s[i].trim().isEmpty) {
      i++;
    }
  }
}

class _Node {
  const _Node(this.id, this.label, this.shape, this.explicit);
  final String id, label;
  final MermaidFlowNodeShape shape;
  final bool explicit;
}

class _Link {
  const _Link(
    this.label,
    this.style,
    this.start,
    this.end, {
    this.hidden = false,
  });
  final bool hidden;
  final String label;
  final MermaidFlowLineStyle style;
  final MermaidFlowMarker start, end;
}

List<String> _statements(String source) {
  final out = <String>[], b = StringBuffer(), stack = <String>[];
  var quote = false, escape = false, pipeLabel = false;
  void flush() {
    final s = b.toString().trim();
    if (s.isNotEmpty && !s.startsWith('%%')) out.add(s);
    b.clear();
  }

  for (var i = 0; i < source.length; i++) {
    final x = source[i], next = i + 1 < source.length ? source[i + 1] : '';
    if (escape) {
      b.write(x);
      escape = false;
      continue;
    }
    if (x == r'\' && (next == '"' || next == '|')) {
      b.write(x);
      escape = true;
      continue;
    }
    if (x == '"') {
      quote = !quote;
      b.write(x);
      continue;
    }
    if (!quote) {
      if (stack.isEmpty && !pipeLabel && x == '%' && next == '%') {
        if (RegExp(r'^%%\s*\{').hasMatch(source.substring(i))) {
          throw FormatException(tr("Mermaid directives are unsupported."));
        }
        while (i < source.length && source[i] != '\n') {
          i++;
        }
        flush();
        continue;
      }
      if (stack.isEmpty && x == '|') pipeLabel = !pipeLabel;
      if (!pipeLabel && (x == '[' || x == '{' || x == '(')) {
        stack.add(
          x == '['
              ? ']'
              : x == '{'
              ? '}'
              : ')',
        );
      } else if (stack.isNotEmpty && x == stack.last) {
        stack.removeLast();
      }
      if (stack.isEmpty && !pipeLabel && (x == '\n' || x == ';')) {
        flush();
        continue;
      }
    }
    b.write(x);
  }
  if (quote || pipeLabel || stack.isNotEmpty) {
    throw FormatException(tr("Unclosed Mermaid label."));
  }
  flush();
  return out;
}

final _idCharacter = RegExp(r'[\p{L}\p{N}\p{M}_-]', unicode: true);

_Node _node(_Cursor c) {
  c.ws();
  final start = c.i;
  while (!c.end && _idCharacter.hasMatch(c.s[c.i])) {
    if (c.s[c.i] == '-' &&
        c.i + 1 < c.s.length &&
        ['-', '.', '>'].contains(c.s[c.i + 1])) {
      break;
    }
    c.i++;
  }
  if (start == c.i) throw FormatException(tr("Expected a node ID."));
  final id = c.s.substring(start, c.i), endId = c.i;
  if (c.s.startsWith('@{', c.i)) return _described(c, id);
  // A flag follows its id at once: `A >text]` is no node.
  final flag = !c.end && c.s[c.i] == '>';
  c.ws();
  for (final (open, closes) in MermaidFlowNodeShape.brackets) {
    if (!c.s.startsWith(open, c.i) || (open == '>' && !flag)) continue;
    c.i += open.length;
    final begin = c.i;
    final (left, right) = switch (open[open.length - 1]) {
      '(' => ('(', ')'),
      '{' => ('{', '}'),
      _ => ('[', ']'),
    };
    var depth = 0, quoted = false;
    for (; !c.end; c.i++) {
      final x = c.s[c.i];
      if (x == '"') quoted = !quoted;
      if (quoted) continue;
      if (depth == 0) {
        for (final MapEntry(key: close, value: shape) in closes.entries) {
          if (!c.s.startsWith(close, c.i)) continue;
          final label = _plainLabel(c.s.substring(begin, c.i));
          c.i += close.length;
          return _Node(id, label, shape, true);
        }
      }
      if (x == left) depth++;
      if (x == right && depth > 0) depth--;
    }
    throw FormatException(tr("Unclosed node label."));
  }
  c.i = endId;
  return _Node(id, id, MermaidFlowNodeShape.rectangle, false);
}

/// `A@{ shape: cyl, label: "Store" }`.
_Node _described(_Cursor c, String id) {
  final end = c.s.indexOf('}', c.i);
  if (end < 0) throw FormatException(tr("Unclosed node label."));
  var shape = MermaidFlowNodeShape.rectangle, label = id;
  for (final entry in RegExp(
    r'(\w+)\s*:\s*("[^"]*"|[^,}]+)',
  ).allMatches(c.s.substring(c.i + 2, end))) {
    final value = entry.group(2)!.trim();
    if (entry.group(1) == 'shape') shape = MermaidFlowNodeShape.named(value);
    if (entry.group(1) == 'label') label = _plainLabel(value);
  }
  c.i = end + 1;
  return _Node(id, label, shape, true);
}

// The links as Mermaid reads them: whole ones of any length, and the openings
// of those with words in the middle.
final _wholeLink = RegExp(r'([<ox]?)(~{3,}|--+[-xo>]|==+[=xo>]|-?\.+-[xo>]?)');
final _linkOpening = RegExp(r'([<ox]?)(--|==|-\.)');
final _linkEnds = {
  '--': RegExp(r'\s*(--+[-xo>])'),
  '==': RegExp(r'\s*(==+[=xo>])'),
  '-.': RegExp(r'\s*(-?\.+-[xo>]?)'),
};

_Link _edge(_Cursor c) {
  c.ws();
  var label = '';
  String operator, head;
  final whole = _wholeLink.matchAsPrefix(c.s, c.i);
  if (whole != null) {
    head = whole.group(1)!;
    operator = whole.group(2)!;
    c.i = whole.end;
    c.ws();
    if (!c.end && c.s[c.i] == '|') {
      final begin = ++c.i;
      var quoted = false, escaped = false;
      while (!c.end) {
        final ch = c.s[c.i];
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          quoted = !quoted;
        } else if (ch == '|' && !quoted) {
          break;
        }
        c.i++;
      }
      if (c.end) throw FormatException(tr("Unclosed edge label."));
      label = c.s.substring(begin, c.i);
      c.i++;
    }
  } else {
    final opening = _linkOpening.matchAsPrefix(c.s, c.i);
    if (opening == null) {
      throw FormatException(tr("Unsupported Mermaid edge syntax."));
    }
    head = opening.group(1)!;
    final rest = c.s.substring(opening.end);
    final end = _linkEnds[opening.group(2)!]!.firstMatch(rest);
    if (end == null || end.start == 0) {
      throw FormatException(tr("Incomplete Mermaid edge operator."));
    }
    label = rest.substring(0, end.start);
    operator = end.group(1)!;
    c.i = opening.end + end.end;
  }
  MermaidFlowMarker marker(String sign) => switch (sign) {
    '<' || '>' => MermaidFlowMarker.arrow,
    'o' => MermaidFlowMarker.circle,
    'x' => MermaidFlowMarker.cross,
    _ => MermaidFlowMarker.none,
  };
  final start = marker(head);
  final end = marker(operator[operator.length - 1]);
  if (head == '<' && end == MermaidFlowMarker.none) {
    throw FormatException(tr("Unsupported Mermaid edge syntax."));
  }
  return _Link(
    _plainLabel(label),
    operator.startsWith('=')
        ? MermaidFlowLineStyle.thick
        : operator.contains('.')
        ? MermaidFlowLineStyle.dotted
        : MermaidFlowLineStyle.solid,
    start == end ? start : MermaidFlowMarker.none,
    end,
    hidden: operator.startsWith('~'),
  );
}

String _plainLabel(String value) {
  var label = value.trim();
  if (label.length >= 2 && label.startsWith('"') && label.endsWith('"')) {
    label = label.substring(1, label.length - 1);
  }
  label = label.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  // Words keep their place without their weight, as in "`**bold**`".
  if (label.length > 1 && label.startsWith('`') && label.endsWith('`')) {
    label = label
        .substring(1, label.length - 1)
        .replaceAllMapped(
          RegExp(r'(\*\*|__|\*|_)(?=\S)(.+?)(?<=\S)\1'),
          (match) => match[2]!,
        );
  }
  label = label.replaceAll(
    RegExp(
      r'</?(?:b|i|u|s|em|strong|small|code|span|div|p|sub|sup|font)(?:\s[^<>]*)?>',
      caseSensitive: false,
    ),
    '',
  );
  if (RegExp(r'<[^>]*>').hasMatch(label) ||
      label.contains(String.fromCharCode(96))) {
    throw FormatException(tr("Unsupported Mermaid label markup."));
  }
  // Mermaid's encode/decodeEntities preprocesses #name; and #decimal; before
  // inserting the label into HTML. Flutter keeps only the decoded text.
  label = label.replaceAllMapped(RegExp(r'#(\w+);'), (match) {
    final body = match[1]!;
    return '${RegExp(r'^\d+$').hasMatch(body) ? '&#' : '&'}$body;';
  });
  return html
          .parseFragment(label.replaceAll('<', '&lt;').replaceAll('>', '&gt;'))
          .text ??
      '';
}

Size _measure(MermaidFlowNode node, String? family) {
  final p = _text(node.label, Colors.black, family)..layout();
  final size = node.shape.around(p.size);
  p.dispose();
  return size;
}

TextPainter _text(String t, Color color, String? family) => TextPainter(
  text: TextSpan(
    text: t,
    style: TextStyle(
      fontFamily: family,
      fontSize: 13,
      height: 1.5,
      letterSpacing: 0,
      color: color,
    ),
  ),
  textDirection: TextDirection.ltr,
  textAlign: TextAlign.center,
);
List<List<String>> _scc(List<String> nodes, Map<String, List<String>> adj) {
  var index = 0;
  final ix = <String, int>{},
      low = <String, int>{},
      stack = <String>[],
      on = <String>{},
      out = <List<String>>[];
  void visit(String id) {
    ix[id] = index;
    low[id] = index;
    index++;
    stack.add(id);
    on.add(id);
    for (final n in adj[id]!) {
      if (!ix.containsKey(n)) {
        visit(n);
        low[id] = math.min(low[id]!, low[n]!).toInt();
      } else if (on.contains(n)) {
        low[id] = math.min(low[id]!, ix[n]!).toInt();
      }
    }
    if (low[id] == ix[id]) {
      final component = <String>[];
      late String n;
      do {
        n = stack.removeLast();
        on.remove(n);
        component.add(n);
      } while (n != id);
      out.add(component);
    }
  }

  for (final n in nodes) {
    if (!ix.containsKey(n)) visit(n);
  }
  return out;
}

Offset _bendPoint(Rect a, Rect b, bool vertical, String direction) {
  final reverse = direction == 'BT' || direction == 'RL';
  if (vertical) {
    return Offset(
      b.center.dx,
      reverse ? (a.top + b.bottom) / 2 : (a.bottom + b.top) / 2,
    );
  }
  return Offset(
    reverse ? (a.left + b.right) / 2 : (a.right + b.left) / 2,
    b.center.dy,
  );
}

Path _forwardPath(
  Rect a,
  Rect b,
  bool vertical,
  String direction,
  MermaidFlowNodeShape sa,
  MermaidFlowNodeShape sb, {
  List<Offset> through = const [],
}) {
  final bends = <Offset>[];
  var before = a;
  for (final place in through) {
    final here = Rect.fromCenter(center: place, width: 1, height: 1);
    bends
      ..add(_bendPoint(before, here, vertical, direction))
      ..add(place);
    before = here;
  }
  bends.add(_bendPoint(before, b, vertical, direction));
  return _curve([
    sa.edge(a, bends.first - a.center),
    ...bends,
    sb.edge(b, bends.last - b.center),
  ]);
}

/// d3's curveBasis through three points or more.
Path _curve(List<Offset> points) {
  final start = (points[0] * 5 + points[1]) / 6;
  final path = Path()
    ..moveTo(points.first.dx, points.first.dy)
    ..lineTo(start.dx, start.dy);
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1], b = points[i];
    final next = i + 1 < points.length ? points[i + 1] : b;
    final c1 = (a * 2 + b) / 3;
    final c2 = (a + b * 2) / 3;
    final end = (a + b * 4 + next) / 6;
    path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);
  }
  return path..lineTo(points.last.dx, points.last.dy);
}

/// Reorders each rank by where its neighbours are, if that makes fewer
/// connections cross. The order of the source stays otherwise.
void _untangle(Map<int, List<String>> layers, List<(String, String)> steps) {
  final up = <String, List<String>>{}, down = <String, List<String>>{};
  for (final (a, b) in steps) {
    (down[a] ??= []).add(b);
    (up[b] ??= []).add(a);
  }
  final ranks = layers.keys.toList()..sort();
  int crossings() {
    var total = 0;
    for (var k = 1; k < ranks.length; k++) {
      final above = layers[ranks[k - 1]]!;
      final at = {for (final (i, id) in layers[ranks[k]]!.indexed) id: i};
      // Counts inversions with a tree over the positions of the lower rank.
      final tree = List.filled(at.length + 1, 0);
      var seen = 0;
      for (final id in above) {
        final ends = [
          for (final to in down[id] ?? const <String>[])
            if (at[to] case final int position) position,
        ];
        for (final end in ends) {
          var smaller = 0;
          for (var i = end + 1; i > 0; i -= i & -i) {
            smaller += tree[i];
          }
          total += seen - smaller;
        }
        for (final end in ends) {
          for (var i = end + 1; i < tree.length; i += i & -i) {
            tree[i]++;
          }
          seen++;
        }
      }
    }
    return total;
  }

  var least = crossings();
  if (least == 0) return;
  var best = {
    for (final rank in ranks) rank: [...layers[rank]!],
  };
  for (var round = 0; round < 8 && least > 0; round++) {
    final downwards = round.isEven;
    for (final rank in downwards ? ranks.skip(1) : ranks.reversed.skip(1)) {
      final beside = layers[rank + (downwards ? -1 : 1)];
      if (beside == null) continue;
      final at = {for (final (i, id) in beside.indexed) id: i};
      final layer = layers[rank]!;
      final wish = <String, double>{};
      for (final (i, id) in layer.indexed) {
        final near = [
          for (final other in (downwards ? up : down)[id] ?? const <String>[])
            if (at[other] case final int position) position,
        ];
        wish[id] = near.isEmpty
            ? i * beside.length / layer.length
            : near.reduce((a, b) => a + b) / near.length;
      }
      final order = {for (final (i, id) in layer.indexed) id: i};
      layer.sort((a, b) {
        final by = wish[a]!.compareTo(wish[b]!);
        return by != 0 ? by : order[a]!.compareTo(order[b]!);
      });
    }
    final now = crossings();
    if (now < least) {
      least = now;
      best = {
        for (final rank in ranks) rank: [...layers[rank]!],
      };
    }
  }
  layers.addAll(best);
}

/// The heading of a subgraph and the room around what it holds.
const _groupHead = 34.0, _groupPad = 16.0;

/// A layout with subgraphs: each is laid out alone and then stands as one node
/// among its neighbours.
MermaidFlowchartLayout _layoutGroups(
  MermaidFlowchartGraph graph,
  String? fontFamily, {
  required double nodeSpacing,
  required double rankSpacing,
  required double diagramPadding,
}) {
  final groups = {for (final group in graph.groups) group.id: group};
  final nodes = {for (final node in graph.nodes) node.id: node};
  // What holds [id], the nearest first and the page, null, last.
  List<String?> around(String id) {
    final chain = <String?>[];
    String? at = nodes.containsKey(id) ? nodes[id]!.group : groups[id]!.parent;
    while (at != null) {
      chain.add(at);
      at = groups[at]!.parent;
    }
    return chain..add(null);
  }

  // Each connection belongs to the smallest frame around both of its ends,
  // between the two things that stand there.
  final inside = <String?, List<(MermaidFlowEdge, String, String)>>{};
  for (final edge in graph.edges) {
    final from = [edge.from, ...around(edge.from)];
    final to = [edge.to, ...around(edge.to)];
    // A frame that is an end holds the other end: it has no line of its own.
    if (from.contains(edge.to) != to.contains(edge.from)) continue;
    final a = from.indexWhere((at) => to.skip(1).contains(at), 1);
    final home = from[a];
    (inside[home] ??= []).add((
      edge,
      from[a - 1]!,
      to[to.indexOf(home, 1) - 1]!,
    ));
  }

  final nodeBounds = <String, Rect>{};
  final contentWidth = <String, double>{};
  final groupBounds = <String, Rect>{};
  final edges = <MermaidFlowEdge, MermaidFlowchartEdgeLayout>{};
  final homes = <MermaidFlowEdge, String?>{};
  String directionOf(String? id) =>
      (id == null ? null : groups[id]!.direction) ??
      (id == null ? graph.direction : directionOf(groups[id]!.parent));

  // Lays out what stands in [home] and returns its size. Every position is
  // relative to it until [place] moves it.
  late final void Function(String? home, Offset by) place;
  place = (home, by) {
    for (final node in graph.nodes.where((node) => node.group == home)) {
      nodeBounds[node.id] = nodeBounds[node.id]!.shift(by);
    }
    for (final MapEntry(key: edge, value: at) in homes.entries) {
      if (at != home || edges[edge] == null) continue;
      final old = edges[edge]!;
      edges[edge] = MermaidFlowchartEdgeLayout(
        edge,
        old.path.shift(by),
        old.labelCenter + by,
      );
    }
    for (final group in graph.groups.where((group) => group.parent == home)) {
      groupBounds[group.id] = groupBounds[group.id]!.shift(by);
      place(group.id, by);
    }
  };
  Size lay(String? home) {
    final children = graph.groups.where((group) => group.parent == home);
    final sizes = <String, Size>{};
    for (final child in children) {
      final heading = _text(child.label, Colors.black, fontFamily)..layout();
      final inner = lay(child.id);
      contentWidth[child.id] = inner.width;
      sizes[child.id] = Size(
        math.max(inner.width, heading.width) + 2 * _groupPad,
        inner.height + _groupHead + _groupPad,
      );
      heading.dispose();
    }
    final here = inside[home] ?? const [];
    final standIns = [
      for (final (edge, from, to) in here)
        MermaidFlowEdge(
          from,
          to,
          edge.label,
          edge.lineStyle,
          edge.startMarker,
          edge.endMarker,
        ),
    ];
    final layout = layoutNativeMermaidFlowchart(
      MermaidFlowchartGraph(directionOf(home), [
        for (final node in graph.nodes)
          if (node.group == home) node,
        for (final child in children)
          MermaidFlowNode(
            child.id,
            child.label,
            MermaidFlowNodeShape.rectangle,
          ),
      ], standIns),
      fontFamily: fontFamily,
      nodeSizes: sizes,
      nodeSpacing: nodeSpacing,
      rankSpacing: rankSpacing,
      diagramPadding: home == null ? diagramPadding : 0,
    );
    for (final item in layout.nodes) {
      final id = item.node.id;
      if (!groups.containsKey(id)) {
        nodeBounds[id] = item.bounds;
        continue;
      }
      groupBounds[id] = item.bounds;
      place(
        id,
        item.bounds.topLeft +
            Offset((item.bounds.width - contentWidth[id]!) / 2, _groupHead),
      );
    }
    for (final (i, (edge, from, to)) in here.indexed) {
      homes[edge] = home;
      // One that ends deeper inside a frame is drawn once all is in place.
      if (from == edge.from && to == edge.to) edges[edge] = layout.edges[i];
    }
    return layout.size;
  }

  final size = lay(null);
  MermaidFlowchartEdgeLayout across(MermaidFlowEdge edge) {
    (Rect, MermaidFlowNodeShape) end(String id) => nodes.containsKey(id)
        ? (nodeBounds[id]!, nodes[id]!.shape)
        : (groupBounds[id]!, MermaidFlowNodeShape.rectangle);
    final (a, sa) = end(edge.from);
    final (b, sb) = end(edge.to);
    final direction = directionOf(homes[edge]);
    final ahead = switch (direction) {
      'LR' => b.left > a.right,
      'RL' => b.right < a.left,
      'BT' => b.bottom < a.top,
      _ => b.top > a.bottom,
    };
    final vertical = direction == 'TB' || direction == 'BT';
    if (ahead) {
      return MermaidFlowchartEdgeLayout(
        edge,
        _forwardPath(a, b, vertical, direction, sa, sb),
        _bendPoint(a, b, vertical, direction),
      );
    }
    final middle = (a.center + b.center) / 2;
    return MermaidFlowchartEdgeLayout(
      edge,
      _curve([
        sa.edge(a, b.center - a.center),
        middle,
        sb.edge(b, a.center - b.center),
      ]),
      middle,
    );
  }

  int depth(MermaidFlowGroup group) => around(group.id).length;
  return MermaidFlowchartLayout(
    size,
    [
      for (final node in graph.nodes)
        MermaidFlowchartNodeLayout(node, nodeBounds[node.id]!),
    ],
    [
      for (final edge in graph.edges)
        if (homes.containsKey(edge)) edges[edge] ?? across(edge),
    ],
    groups: [
      for (final group in [
        ...graph.groups,
      ]..sort((a, b) => depth(a).compareTo(depth(b))))
        if (groupBounds[group.id] case final Rect bounds)
          MermaidFlowchartGroupLayout(group, bounds),
    ],
  );
}

/// A connection that leads back runs along the nearer edge of the chart, in
/// the lane [track] away from it. One to its own node is a small loop.
Path _backPath(Rect a, Rect b, bool vertical, double track, double extent) {
  final across = vertical ? a.center.dx : a.center.dy;
  final leading = a != b && across <= extent / 2;
  if (a == b) {
    final side = vertical ? a.centerRight : a.bottomCenter;
    final along = vertical ? const Offset(0, 1) : const Offset(1, 0);
    final out = vertical ? const Offset(1, 0) : const Offset(0, 1);
    final reach = math.min(8.0, (vertical ? a.height : a.width) / 4);
    return _curve([
      side - along * reach,
      side - along * reach + out * 18,
      side + along * reach + out * 18,
      side + along * reach,
    ]);
  }
  final lane = leading ? track : extent - track;
  final start = vertical
      ? (leading ? a.centerLeft : a.centerRight)
      : (leading ? a.topCenter : a.bottomCenter);
  final end = vertical
      ? (leading ? b.centerLeft : b.centerRight)
      : (leading ? b.topCenter : b.bottomCenter);
  final first = vertical ? Offset(lane, start.dy) : Offset(start.dx, lane);
  final second = vertical ? Offset(lane, end.dy) : Offset(end.dx, lane);
  Offset towards(Offset from, Offset to) {
    final way = to - from;
    return way.distance == 0
        ? from
        : from + way / way.distance * math.min(8, way.distance / 2);
  }

  final path = Path()..moveTo(start.dx, start.dy);
  for (final (before, corner, after) in [
    (start, first, second),
    (first, second, end),
  ]) {
    final into = towards(corner, before), out = towards(corner, after);
    path
      ..lineTo(into.dx, into.dy)
      ..quadraticBezierTo(corner.dx, corner.dy, out.dx, out.dy);
  }
  return path..lineTo(end.dx, end.dy);
}
