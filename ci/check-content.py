#!/usr/bin/env python3
"""课程内容静态校验(不用 Docker):字段完整/引用有效/覆盖口径一致/已补强章节不回退。

用法: python3 ci/check-content.py
补强进度推进时,把新达标的章节加进 DEEPENED,门槛只升不降。
"""
import collections
import hashlib
import json
import os
import re
import sys

def plain_len(html):
    """去 HTML 标签后的正文字数(深度口径,不许靠标签凑字数)。"""
    return len(re.sub(r"<[^>]+>", "", html or ""))

# 已按补强标准扩写的章节: (科目id, 章节id) -> lesson正文(去标签)/example/quiz讲解 字数下限
DEEPENED = {
    ("ai", 2): (1000, 120, 60),   # 提示词工程
    ("ai", 3): (1000, 120, 60),   # 提示词反推
    ("ai", 5): (1000, 120, 60),   # Skill 技能
    ("ai", 8): (1000, 120, 60),   # Agent 与多 Agent
    ("ai", 11): (1000, 120, 60),  # 选型与成本
    ("docker", 0): (1100, 120, 60), ("docker", 6): (1100, 120, 60),
    ("docker", 11): (1100, 120, 60), ("python", 4): (1100, 120, 60),
    ("php", 4): (1100, 120, 60), ("go", 1): (1100, 120, 60),
    ("go", 2): (1100, 120, 60), ("mysql", 2): (1100, 120, 60),
    ("redis", 1): (1100, 120, 60), ("redis", 2): (1100, 120, 60),
    ("redis", 4): (1100, 120, 60), ("shell", 2): (1100, 120, 60),
    ("server", 3): (1100, 120, 60), ("server", 7): (1100, 120, 60),
    ("server", 10): (1100, 120, 60),
}

# 已按"每科排错>=30条真实问题"补齐的科目,下限只升不降
TS_FLOOR = {"docker": 30, "python": 30, "php": 30, "go": 30,
            "nginx": 30, "mysql": 30, "redis": 30, "shell": 30,
            "ai": 30, "server": 30, "node": 30}

subs = json.load(open("app-lab/subjects.json", encoding="utf-8"))
errors = []

# 规模断言: 科目/章节数固定, 删科目删章必须报警(改规模时同步改这里与文档)
total_chapters = sum(len(s["chapters"]) for s in subs)
if len(subs) != 11:
    errors.append(f"科目数 {len(subs)} != 11")
if total_chapters != 74:
    errors.append(f"章节数 {total_chapters} != 74")

# 任务 id 全局唯一; scenario 必须带 predict(否则后端无条件记练过)
seen_task_ids = set()
for s in subs:
    for c in s["chapters"]:
        for t in c["tasks"]:
            if t["id"] in seen_task_ids:
                errors.append(f"任务 id 重复: {t['id']}")
            seen_task_ids.add(t["id"])
            if t.get("action") == "scenario" and not t.get("predict"):
                errors.append(f"{s['id']} 第{c['id']}章: scenario 任务 {t['id']} 缺 predict")
            pred = t.get("predict")
            if pred and not (0 <= pred.get("answer", -1) < len(pred.get("options", []))):
                errors.append(f"{s['id']} 第{c['id']}章: 任务 {t['id']} predict 答案越界")

# 答案位置分布: 不许全在同一位/可摸规律(每位占比 15%-50%), 每章小测不许恒定模式
def check_answer_dist(label, items):
    three = [i for i in items if len(i.get("options", [])) == 3]
    if not three:
        return
    dist = collections.Counter(i["answer"] for i in three)
    for pos in range(3):
        share = dist.get(pos, 0) / len(three)
        if share < 0.15 or share > 0.50:
            errors.append(f"{label} 答案位置 {pos} 占比 {share:.0%} 不均衡(共 {len(three)} 题, 分布 {dict(dist)})")

check_answer_dist("小测", [q for s in subs for c in s["chapters"] for q in c["quiz"]])
check_answer_dist("predict", [t["predict"] for s in subs for c in s["chapters"]
                              for t in c["tasks"] if t.get("predict")])
check_answer_dist("情景判断", [t["predict"] for s in subs for c in s["chapters"]
                               for t in c["tasks"] if t.get("action") == "scenario" and t.get("predict")])
check_answer_dist("故障演练", [t["predict"] for s in subs for c in s["chapters"]
                               for t in c["tasks"] if t.get("action") == "fault" and t.get("predict")])
check_answer_dist("误区题", [p for s in subs for c in s["chapters"] for p in c.get("pitfalls", [])])
for s in subs:
    for c in s["chapters"]:
        pattern = tuple(q["answer"] for q in c["quiz"])
        if pattern == (0, 1, 2) or (len(pattern) > 1 and len(set(pattern)) == 1):
            errors.append(f"{s['id']} 第{c['id']}章 {c['title']}: 小测答案模式恒定 {pattern}")

# 选项长度泄露: 答案不能靠"选最长的"蒙对(严格唯一最长占比 >50% 报 FAIL)
def check_length_leak(label, items):
    items = [i for i in items if len(i.get("options", [])) >= 2]
    if not items:
        return
    longest = 0
    for i in items:
        lens = [len(o) for o in i["options"]]
        if lens[i["answer"]] == max(lens) and lens.count(max(lens)) == 1:
            longest += 1
    share = longest / len(items)
    if share > 0.50:
        errors.append(f"{label} 最长即答案 {longest}/{len(items)}={share:.0%} > 50%(选项长度泄露,干扰项需等长化)")

check_length_leak("小测", [q for s in subs for c in s["chapters"] for q in c["quiz"]])
check_length_leak("predict", [t["predict"] for s in subs for c in s["chapters"]
                              for t in c["tasks"] if t.get("predict")])

# 先学后排错: 故障演练必须在本章任务末尾(学完练完测完再排错)
for s in subs:
    for c in s["chapters"]:
        actions = [t.get("action") for t in c["tasks"]]
        if "fault" in actions:
            first_fault = actions.index("fault")
            if any(a != "fault" for a in actions[first_fault:]):
                errors.append(f"{s['id']} 第{c['id']}章 {c['title']}: 故障任务不在任务末尾(先学后排错)")

# 排错出处: 全部条目必须带真实 sourceUrl(旧 165 条已于 2027-01-02 补齐)
missing_source_url = sum(1 for s in subs for e in s.get("troubleshooting", [])
                         if not e.get("sourceUrl"))
if missing_source_url > 0:
    errors.append(f"排错缺 sourceUrl {missing_source_url} 条 > 上限 0(每条排错必须带真实出处)")

node_ids = set()
task_nodes = set()
for s in subs:
    for c in s["chapters"]:
        for n in c["nodes"]:
            if n["id"] in node_ids:
                errors.append(f"节点 id 重复: {n['id']}")
            node_ids.add(n["id"])
        for t in c["tasks"]:
            task_nodes.add(t["node"])

for s in subs:
    if not s.get("troubleshooting"):
        errors.append(f"{s['id']}: 排错库为空")
    if len(s.get("troubleshooting", [])) < TS_FLOOR.get(s["id"], 0):
        errors.append(f"{s['id']}: 排错 {len(s['troubleshooting'])} 条 < 下限 {TS_FLOOR[s['id']]}")
    seen_symptom = set()
    for e in s.get("troubleshooting", []):
        if e["symptom"] in seen_symptom:
            errors.append(f"{s['id']}: 排错症状重复 {e['symptom']}")
        seen_symptom.add(e["symptom"])
        if e.get("sourceUrl") and not e["sourceUrl"].startswith(("https://", "http://")):
            errors.append(f"{s['id']}: 出处链接不合法 {e['symptom']}")
    for e in s.get("troubleshooting", []):
        for k in ("symptom", "cause", "fix", "commands", "verify", "source", "severity"):
            if not e.get(k):
                errors.append(f"{s['id']} 排错条目缺 {k}: {e.get('symptom')}")
    for c in s["chapters"]:
        where = f"{s['id']} 第{c['id']}章 {c['title']}"
        for k in ("lesson", "example", "cheat", "nodes", "tasks", "quiz"):
            if not c.get(k):
                errors.append(f"{where}: 缺 {k}")
        if plain_len(c.get("lesson", "")) < 1250:
            errors.append(f"{where}: lesson 正文 {plain_len(c['lesson'])} 字 < 1250 深度下限(去标签计)")
        for t in c["tasks"]:
            if t["node"] not in node_ids:
                errors.append(f"{where}: 任务 {t['id']} 挂了不存在的节点 {t['node']}")
        for n in c["nodes"]:
            expect = "task" if n["id"] in task_nodes else "reading"
            if n.get("coverage") != expect:
                errors.append(
                    f"{where}: 节点 {n['id']} coverage={n.get('coverage')} 与任务挂载不一致(应为 {expect})")
        for q in c["quiz"]:
            if not q.get("explain"):
                errors.append(f"{where}: 小测缺讲解 {q.get('q')}")
            if not (0 <= q.get("answer", -1) < len(q.get("options", []))):
                errors.append(f"{where}: 小测答案越界 {q.get('q')}")
        floor = DEEPENED.get((s["id"], c["id"]))
        if floor:
            lesson_min, example_min, explain_min = floor
            if plain_len(c["lesson"]) < lesson_min:
                errors.append(f"{where}: lesson 正文 {plain_len(c['lesson'])} 字 < 下限 {lesson_min}(去标签计)")
            if len(c["example"]) < example_min:
                errors.append(f"{where}: example {len(c['example'])} 字 < 下限 {example_min}")
            for q in c["quiz"]:
                if len(q["explain"]) < explain_min:
                    errors.append(f"{where}: 小测讲解 {len(q['explain'])} 字 < 下限 {explain_min}: {q['q']}")
            if "给客户怎么讲" not in c["lesson"]:
                errors.append(f"{where}: 缺「给客户怎么讲」段")

server_js = open("app-lab/server.js", encoding="utf-8").read()
for s in subs:
    faults = [t for c in s["chapters"] for t in c["tasks"] if t.get("action") == "fault"]
    if len(faults) < 3:
        errors.append(f"{s['id']}: 故障注入 {len(faults)} 个 < 下限 3")
    for t in faults:
        if f"kind === '{t.get('fault')}'" not in server_js:
            errors.append(f"{s['id']}: 故障 {t['id']} 的 kind={t.get('fault')} 后端未实现")

for case in ("fastapi", "laravel", "thinkphp", "wordpress", "express", "static"):
    for base in ("app-lab/cases", "cases"):
        if not os.path.exists(f"{base}/{case}/docker-compose.yml"):
            errors.append(f"案例 {case} 缺 {base}/{case}/docker-compose.yml")
case_chapters = {(s["id"], c["id"]): c.get("case") for s in subs for c in s["chapters"] if c.get("case")}
for want in ("wordpress", "express", "static"):
    if want not in case_chapters.values():
        errors.append(f"案例 {want} 未挂到任何章节")

def tree_hashes(root, skip_prefixes=()):
    out = {}
    for dirpath, _dirnames, filenames in os.walk(root):
        for name in filenames:
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, root)
            if any(rel == p or rel.startswith(p + os.sep) for p in skip_prefixes):
                continue
            out[rel] = hashlib.sha256(open(path, "rb").read()).hexdigest()
    return out

for root_a, root_b, skip in (("docs", "app-lab/docs", ()),
                             ("cases", "app-lab/cases", ("original",))):
    hashes_a, hashes_b = tree_hashes(root_a), tree_hashes(root_b, skip)
    for rel in sorted(set(hashes_a) | set(hashes_b)):
        if rel not in hashes_a:
            errors.append(f"目录不一致: {root_b}/{rel} 存在但 {root_a}/ 无")
        elif rel not in hashes_b:
            errors.append(f"目录不一致: {root_a}/{rel} 存在但 {root_b}/ 无")
        elif hashes_a[rel] != hashes_b[rel]:
            errors.append(f"目录不一致: {root_a}/{rel} 与 {root_b}/{rel} 内容不同")

glossary = json.load(open("app-lab/glossary.json", encoding="utf-8"))["terms"]
if len(glossary) < 200:
    errors.append(f"术语表 {len(glossary)} 条 < 下限 200")
for t in glossary:
    if not t.get("zh") or not t.get("desc") or len(t["desc"]) < 8:
        errors.append(f"术语缺通俗解释: {t.get('zh')}")

total_nodes = len(node_ids)
covered = len(node_ids & task_nodes)
print(f"科目 {len(subs)} 章节 {sum(len(s['chapters']) for s in subs)} "
      f"节点 {total_nodes} 任务覆盖 {covered} 仅阅读 {total_nodes - covered} "
      f"已补强章节 {len(DEEPENED)}")
if errors:
    print("\n".join("FAIL " + e for e in errors))
    sys.exit(1)
print("content-check-ok")
