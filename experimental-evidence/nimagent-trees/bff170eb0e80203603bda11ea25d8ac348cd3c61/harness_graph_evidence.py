"""Strict, privacy-safe projection of SDK harness topology (not arbitrary JSON).

Old receipts have no graph. A malformed new graph is not silently treated as
historical evidence. Host-provided names, descriptions and schemas are never copied.
"""
import re

SCHEMA = "nimagent.harness-graph/1"
SCOPE = "observed_bindings_opaque_internals"
FIXED = {
    "agent": {"agent"}, "provider": {"provider"}, "session": {"session"},
    "storage": {"memory_storage", "file_storage", "opaque_storage"},
    "journal": {"journal"}, "memory": {"memory"}, "context": {"context"},
    "request_factory": {"opaque_callback"}, "contributors": {"contributors"},
    "role": {"role_source"}, "refreshers": {"evidence_refreshers"},
    "role_control": {"role_control"}, "presentation": {"presentation"},
    "behavior": {"behavior"}, "call_normalizer": {"call_normalizer"},
    "goal_observers": {"goal_observers"}, "control": {"control"},
    "controls": {"control_declarations"}, "metatools": {"opaque_metatools"},
    "hooks": {"hooks"}, "workspace": {"workspace"}, "vector_memory": {"vector_memory"},
    "skills": {"skills"}, "registry": {"tool_registry"}, "cognition": {"cognition"},
    "classifier": {"opaque_callback"},
}
TOOL_GROUPS = ("work_read", "work_search", "work_edit", "work_command", "shell",
    "workspace", "discovery", "retrieval", "documentary", "mission", "git", "web_search",
    "delegation_parent_provider", "delegation_explicit_provider", "opaque")
FIXED.update({"tool_" + group: {"tool_" + group} for group in TOOL_GROUPS})
FIXED.update({"child_" + group: {"declared_child_endpoint"} for group in TOOL_GROUPS
              if group.startswith("delegation_")})
MODULES = {"cmk" + kind for kind in ("Custom", "Workspace", "Work", "Cognition",
    "Documentary", "Role", "Shell", "Session", "Git", "Secret", "Search", "Research",
    "ProceduralLearning", "ProceduralEvents", "Practice", "Deliberation", "StateMachine")}
RELATIONS = {"uses", "backed_by", "facade_of", "dispatches", "registered",
    "delegates_to", "inherits_provider", "installed", "installed_controls",
    "installation_net_change", "shapes"}
ENUMS = {
    "execution": {"emReAct","emDirect","emPlanAndExecute","emStructured","emStream"},
    "runtime": {"rtOneShot","rtInteractive","rtDaemon"},
    "editor_contract": {"none","exact","hashline","patch","declared","compact","separate","opaque"},
    "normalization_level": {"nlValidate","nlWhitespace","nlEnvelope"},
}
FLAGS = {"normalization", "parallel_tools", "security", "verified_effects"}
COUNTS = {"read_only_tools", "verified_tools", "opaque_tools"}
LISTS = {
    "effort_components": ("ecBudgetHints","ecReadHints","ecReserveReport","ecAuthorityStop","ecStagnationReport"),
    "cognitive_methods": ("direct","decomposition","deduction","abduction","induction","analogy",
                          "exploration","research","critique","synthesis","verification"),
}


def require(condition):
    if not condition:
        raise ValueError("Invalid SDK harness graph")


def validate_graph(value):
    require(isinstance(value, dict) and set(value) == {"schema","scope","nodes","edges","settings"}
            and value["schema"] == SCHEMA and value["scope"] == SCOPE)
    nodes, edges, settings = value["nodes"], value["edges"], value["settings"]
    require(isinstance(nodes,list) and 1 <= len(nodes) <= 1024 and
            isinstance(edges,list) and len(edges) <= 4096 and isinstance(settings,dict))
    ids = set()
    for node in nodes:
        require(isinstance(node,dict) and set(node) == {"id","kind","count"})
        name, kind, count = node["id"], node["kind"], node["count"]
        require(isinstance(name,str) and isinstance(kind,str) and name not in ids and
                type(count) is int and 0 <= count <= 100000)
        require(kind in FIXED.get(name,set()) or
                (re.fullmatch(r"module_(0|[1-9][0-9]{0,2})",name) is not None and kind in MODULES and count == 1))
        ids.add(name)
    require({"agent","context"} <= ids)
    links = set()
    for edge in edges:
        require(isinstance(edge,dict) and set(edge) == {"from","to","relation","count"})
        a,b,relation,count = edge["from"],edge["to"],edge["relation"],edge["count"]
        require(all(isinstance(x,str) for x in (a,b,relation)) and a in ids and b in ids and
                relation in RELATIONS and type(count) is int and 0 < abs(count) <= 100000 and
                (count > 0 or relation == "installation_net_change") and (a,b,relation) not in links)
        links.add((a,b,relation))
    require(set(settings) == set(ENUMS) | FLAGS | COUNTS | set(LISTS))
    for k, allowed in ENUMS.items():
        require(isinstance(settings[k],str) and settings[k] in allowed)
    for k in FLAGS:
        require(type(settings[k]) is bool)
    for k in COUNTS:
        require(type(settings[k]) is int and 0 <= settings[k] <= 100000)
    for k, ordered in LISTS.items():
        xs = settings[k]
        require(isinstance(xs,list) and all(isinstance(x,str) and x in ordered for x in xs)
                and xs == [x for x in ordered if x in xs])
    return value


def configuration_graph(config):
    if isinstance(config,dict) and "harness_graph" in config:
        return validate_graph(config["harness_graph"])
    return None


def observations(result, digest):
    """Unique graph bodies and ordinal snapshots, preserving before and after."""
    graphs = {}
    snapshots = {}
    for phase in ("configured_before", "configured_after"):
        sequence = result.get(phase, [])
        if not isinstance(sequence,list):
            raise ValueError("Invalid SDK assembly snapshots")
        hashes = []
        for config in sequence:
            graph = configuration_graph(config)
            key = digest(graph) if graph is not None else None
            if key is not None:
                graphs[key] = graph
            hashes.append(key)
        snapshots[phase] = hashes
    primary = configuration_graph(result.get("effective_configuration"))
    if primary is not None:
        key = digest(primary)
        require(snapshots["configured_before"] and snapshots["configured_before"][0] == key)
        graphs[key] = primary
    return {"graphs": graphs, **snapshots} if graphs else None


def verified_primary(row, digest):
    """Check graph bodies and snapshot references before offline learning."""
    descriptor = row.get("harness_descriptor") or {}
    key = descriptor.get("structure_sha256")
    evidence = row.get("harness_structure")
    if key is None and evidence is None:
        return None  # legacy: unknown, not an all-zero architecture
    require(isinstance(key,str) and isinstance(evidence,dict) and
            set(evidence) == {"graphs","configured_before","configured_after"})
    graphs = evidence["graphs"]
    require(isinstance(graphs,dict) and all(isinstance(k,str) and
            digest(validate_graph(g)) == k for k,g in graphs.items()))
    for phase in ("configured_before","configured_after"):
        sequence = evidence[phase]
        require(isinstance(sequence,list) and all(h is None or
            isinstance(h,str) and h in graphs for h in sequence))
    require(evidence["configured_before"] and evidence["configured_before"][0] == key
            and key in graphs and row.get("harness_fingerprint") == digest(descriptor))
    return graphs[key]
