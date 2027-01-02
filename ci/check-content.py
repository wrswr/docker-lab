#!/usr/bin/env python3
"""课程内容静态校验(不用 Docker):字段完整/引用有效/覆盖口径一致/已补强章节不回退。

用法: python3 ci/check-content.py
补强进度推进时,把新达标的章节加进 DEEPENED,门槛只升不降。
"""
import json
import sys

# 已按补强标准扩写的章节: (科目id, 章节id) -> lesson/example/quiz讲解 字数下限
DEEPENED = {
    ("ai", 2): (1200, 120, 60),   # 提示词工程
    ("ai", 3): (1200, 120, 60),   # 提示词反推
    ("ai", 5): (1200, 120, 60),   # Skill 技能
    ("ai", 8): (1200, 120, 60),   # Agent 与多 Agent
    ("ai", 11): (1200, 120, 60),  # 选型与成本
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
            "ai": 30, "server": 30}

subs = json.load(open("app-lab/subjects.json", encoding="utf-8"))
errors = []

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
        if len(c.get("lesson", "")) < 350:
            errors.append(f"{where}: lesson {len(c['lesson'])} 字 < 350 短章下限")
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
            if len(c["lesson"]) < lesson_min:
                errors.append(f"{where}: lesson {len(c['lesson'])} 字 < 下限 {lesson_min}")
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

import os
for case in ("fastapi", "laravel", "thinkphp", "wordpress", "express", "static"):
    for base in ("app-lab/cases", "cases"):
        if not os.path.exists(f"{base}/{case}/docker-compose.yml"):
            errors.append(f"案例 {case} 缺 {base}/{case}/docker-compose.yml")
case_chapters = {(s["id"], c["id"]): c.get("case") for s in subs for c in s["chapters"] if c.get("case")}
for want in ("wordpress", "express", "static"):
    if want not in case_chapters.values():
        errors.append(f"案例 {want} 未挂到任何章节")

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
