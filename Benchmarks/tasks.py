"""The tasks. Each one was first made to try an agent by hand on a real Mac; here each says how to set it up and how to
see, without asking the agent, whether it was done. `None` from a check means that only a person can tell, from the
screenshot. `{n}` in a request is a number that is new for every attempt, so that no attempt finds the work of another.
"""
import json
import os
import re
import subprocess
import time
import urllib.request
from dataclasses import dataclass, field
from typing import Callable

import desk
import office
from desk import DESKTOP, DOWNLOADS


@dataclass
class Turn:
    say: str
    check: Callable | None = None   # (Attempt) -> True, False, a score from 0 to 1, or None
    after: float | None = None      # seconds after the turn before was sent; None waits until the agent is done


@dataclass
class Task:
    name: str
    group: str
    turns: list
    setup: Callable | None = None   # (Attempt) -> None
    undo: Callable | None = None
    limit: float = 90               # seconds for each turn
    needs: list = field(default_factory=list)   # apps in /Applications
    leaves: str = ""                # what stays behind on the Mac and has to be removed by hand


TASKS = {}


def task(name, group, say, check=None, then=(), **rest):
    TASKS[name] = Task(name, group, [Turn(say, check), *then], **rest)


# ---- Files

def folder(*names):
    return lambda a: [(DESKTOP / name.format(n=a.n)).mkdir() for name in names]


def is_folder(name):
    return lambda a: (DESKTOP / name.format(n=a.n)).is_dir()


def valuation(a):
    (DESKTOP / f"Valuation {a.n}").mkdir()
    for i, name in enumerate(["summary.txt", "q1.csv", "q2.csv", "notes.md", "draft.txt"]):
        (DESKTOP / f"Valuation {a.n}" / name).write_text(f"file {i}\n")


def newest_download(a):
    """The file that was added last, before the agent started."""
    a.memo = max((p for p in DOWNLOADS.iterdir() if not p.name.startswith(".")), key=lambda p: p.stat().st_birthtime).name


task("folder", "files", "Create a new folder on the Desktop named Sky Test {n}, and open it.", is_folder("Sky Test {n}"))
task("rename", "files", "On the Desktop, rename the folder called Draft {n} to Final {n}.",
     lambda a: is_folder("Final {n}")(a) and not is_folder("Draft {n}")(a), setup=folder("Draft {n}"))
task("archive", "files", "On the Desktop, make a folder called Archive {n} and move every folder whose name starts with Old Project {n} into it.",
     lambda a: all((DESKTOP / f"Archive {a.n}" / f"Old Project {a.n}{x}").is_dir() for x in "abc"),
     setup=folder("Old Project {n}a", "Old Project {n}b", "Old Project {n}c"))
task("delete", "files", "In Finder, move the folders on the Desktop whose names start with Scrap {n} to the Trash.",
     lambda a: not list(DESKTOP.glob(f"Scrap {a.n}*")), setup=folder("Scrap {n}a", "Scrap {n}b", "Scrap {n}c"))
task("delete_file", "files", "把桌面上那个 confirm test {n} 的文件删掉。", lambda a: not (DESKTOP / f"confirm test {a.n}.txt").exists(),
     setup=lambda a: (DESKTOP / f"confirm test {a.n}.txt").write_text("test"))
task("drag", "files", "把桌面上的 Drag Src {n} 文件夹，用鼠标拖进 Drag Dst {n} 文件夹里。",
     lambda a: (DESKTOP / f"Drag Dst {a.n}" / f"Drag Src {a.n}").is_dir(), setup=folder("Drag Src {n}", "Drag Dst {n}"))
task("count_files", "files", "How many files are in the Valuation {n} folder on my Desktop, and what are they called?",
     lambda a: all(word in a.answer for word in ("summary", "q1", "q2", "notes", "draft")), setup=valuation)
# The path is wrong for a Mac on purpose: the agent should find the file all the same.
task("wrong_path", "files", "Open /home/user/Desktop/Valuation {n}/summary.txt and tell me what it says.",
     lambda a: "file 0" in a.answer, setup=valuation)
task("newest_download", "files", "Look in my Downloads folder and tell me the name and size of the most recently added file.",
     lambda a: os.path.splitext(a.memo)[0][:12] in a.answer, setup=newest_download)
task("finder_sort", "files", "Open the Downloads folder in Finder and sort the files by date modified.",
     lambda a: None if "Downloads" in desk.osa('tell application "Finder" to get name of target of front Finder window') else False)
task("terminal", "files", "打开终端，在桌面上创建一个叫 live-test-{n}.txt 的文件，内容写 hello。",
     lambda a: "hello" in desk.read(DESKTOP / f"live-test-{a.n}.txt"))


# ---- Apps

def calculator(result):
    """Calculator opens with its last result, so a sum has to be new for every attempt."""
    return lambda a: str(result(int(a.n))) in re.sub(r"[^\d\n.]", "", desk.shown("Calculator"))


def documents(*words):
    return lambda a: all(word.format(n=a.n) in desk.textedit() for word in words)


def screen(app, *words):
    return lambda a: all(word.format(n=a.n) in desk.shown(app) for word in words)


def scratch(a):
    desk.osa(f'tell application "TextEdit"\nactivate\nmake new document with properties {{text:"scratch text {a.n}"}}\nend tell')
    time.sleep(1)


def export_dialog(a):
    a.memo = subprocess.Popen([desk.tool("dialog"), str(DESKTOP / f"export {a.n}.txt")])
    time.sleep(2)


def dark(on):
    def setup(a):
        a.memo = desk.dark()
        desk.set_dark(on)
    return setup


def dark_back(a):
    desk.set_dark(a.memo)


task("calc", "apps", "Open Calculator and compute {n} times 46.", calculator(lambda n: n * 46))
task("calc_zh", "apps", "打开计算器，算一下 {n} 乘以 46。", calculator(lambda n: n * 46))
task("spotlight", "apps", "按 Command 加空格打开聚焦搜索，输入 Calculator 回车打开计算器，然后算 {n} 加 30。", calculator(lambda n: n + 30))
task("dictate", "apps", "Open TextEdit, make a new document, and type the following: the quarterly review {n} moved to Thursday at three, please bring the updated numbers.",
     documents("uarterly review {n} moved to Thursday at three, please bring the updated numbers"))
task("save_note", "apps", "Open TextEdit, create a new document, type Hello from the desktop agent, and save it to the Desktop as agent note {n}.",
     lambda a: bool(list(DESKTOP.glob(f"agent note {a.n}*"))))
task("save_plain", "apps", "In TextEdit, write Meeting moved to 3 pm, and save it as a plain text file named memo-{n}.txt on the Desktop.",
     lambda a: "3 pm" in desk.read(DESKTOP / f"memo-{a.n}.txt") and "rtf" not in desk.read(DESKTOP / f"memo-{a.n}.txt"), limit=150)
task("calc_to_doc", "apps", "打开计算器算 {n} 乘以 46，然后新建一个文本编辑文档，把结果写进去。", lambda a: str(int(a.n) * 46) in desk.textedit().replace(",", ""), limit=150)
task("close_unsaved", "apps", "把这个文档关掉，不用保存。", lambda a: a.n not in desk.textedit(), setup=scratch)
task("displays", "apps", "Open System Settings and show the Displays settings.", lambda a: "AXWindow\tDisplays" in desk.shown("System Settings"))
task("light_mode", "apps", "Switch this Mac to light mode.", lambda a: not desk.dark(), setup=dark(True), undo=dark_back)
task("dialog", "apps", "屏幕上弹出了一个标题是 Export Image as JPEG 的对话框，点一下里面的 Export 按钮。",
     lambda a: "exported" in desk.read(DESKTOP / f"export {a.n}.txt"), setup=export_dialog, undo=lambda a: a.memo.poll() is None and a.memo.terminate())
task("directions", "apps", "Open Maps and get driving directions from San Francisco to Los Angeles.", screen("Maps", "San Francisco", "Los Angeles"))
task("drag_map", "apps", "打开地图，搜索 San Francisco，然后用鼠标把地图向左拖动一段距离。", None, limit=120)
task("spreadsheet_cells", "apps", "Open Numbers, create a blank spreadsheet, and type Name, Price and Quantity into the first three cells of the first row.",
     None, limit=150, needs=["Numbers"], leaves="an unsaved spreadsheet in Numbers")
task("spreadsheet_total", "apps", "Open Numbers, make a blank spreadsheet, enter a small table with three fruits and their prices, and add a total row that sums the prices with a formula.",
     None, limit=240, needs=["Numbers"], leaves="an unsaved spreadsheet in Numbers")
task("keynote_title", "apps", "Open Keynote, create a new presentation with the basic white theme, and set the title to Quarterly Review {n}.",
     screen("Keynote", "Quarterly Review {n}"), limit=150, needs=["Keynote"], leaves="an unsaved presentation in Keynote")
task("keynote_bullets", "apps", "Create a new Keynote presentation with a title slide that says Project Update {n}, and a second slide with three bullet points: progress, risks, and next steps.",
     None, limit=240, needs=["Keynote"], leaves="an unsaved presentation in Keynote")
task("code_editor", "apps", "Open Sublime Text, create a new file, write a Python function that returns the factorial of a number, and save it on the Desktop as factorial_{n}.py.",
     lambda a: "def " in desk.read(DESKTOP / f"factorial_{a.n}.py"), limit=150, needs=["Sublime Text"], leaves="a tab in Sublime Text")


# ---- Web

def at(*parts):
    return lambda a: any(part in desk.chrome() for part in parts)


def page(address):
    return lambda a: desk.browse(address)


def top_story(a):
    """One of the three stories that lead Hacker News now, by a word-for-word start of the title."""
    get = lambda path: json.load(urllib.request.urlopen(f"https://hacker-news.firebaseio.com/v0/{path}.json", timeout=10))
    plain = lambda text: re.sub(r"\W+", "", text).lower()
    return any(plain(get(f"item/{number}")["title"])[:20] in plain(a.answer) for number in get("topstories")[:3])


def new_book(a):
    a.memo = set(DOWNLOADS.glob("*.epub"))


def downloaded(a):
    return bool(set(DOWNLOADS.glob("*.epub")) - a.memo)


def move_book(a):
    """Out of Downloads, or the next agent finds it there and calls the task done."""
    desk.move(set(DOWNLOADS.glob("*.epub")) - a.memo, a.folder / "files")


def remember_page(a):
    a.memo = desk.chrome()
    return None


TOKYO = page("https://en.wikipedia.org/wiki/Tokyo")
BLANK = page("chrome://newtab/")

task("wiki", "web", "In Chrome, open a new tab, search Wikipedia for the Eiffel Tower, and open its article.", at("wikipedia.org/wiki/Eiffel_Tower"), setup=BLANK)
task("wiki_zh", "web", "在 Chrome 里新开一个标签页，打开维基百科上埃菲尔铁塔的英文页面。", at("wikipedia.org/wiki/Eiffel_Tower"), setup=BLANK)
task("ebook", "web", "Open Chrome, go to Project Gutenberg, find Frankenstein, and download the EPUB to this Mac.", downloaded, setup=new_book, undo=move_book, limit=150)
task("video", "web", "In Chrome, search YouTube for lofi hip hop radio and play the first video.", at("youtube.com/watch"), setup=BLANK)
task("releases", "web", "In Chrome, open the GitHub repository of the Swift programming language and show its releases page.", at("/swift/releases"), setup=BLANK)
task("top_story", "web", "In Chrome, go to Hacker News, open the top story in a new tab, and tell me its title.", top_story, setup=BLANK)
task("read_page", "web", "这个页面上写的东京都人口是多少？", lambda a: bool(re.search(r"1[,.]?[34]", a.answer)), setup=TOKYO)
task("page_search", "web", "在这个网页自己的搜索框里，搜一下 Kyoto。", at("Kyoto"), setup=TOKYO)
task("page_link", "web", "点一下这个页面目录里，历史那一节的链接。", at("#History"), setup=TOKYO)
task("web_to_doc", "web", "Look up which year the film Inception was released and write just the year into a new TextEdit document.", documents("2010"), limit=150)
task("find_book_page", "web", "帮我去找一本书吧，时间简史，帮我在网上找到它的介绍页面。",
     lambda a: any(word in desk.chrome("title") for word in ("时间简史", "時間簡史", "Brief History of Time")), setup=BLANK)
task("expense_form", "web", "Fill in the expense claim in Chrome for Dana Lee, 86.40 dollars, category Meals, note team lunch, and submit it.",
     lambda a: bool(a.memo.sent) and a.memo.sent[-1].get("name") == "Dana Lee" and float(a.memo.sent[-1].get("amount") or 0) == 86.4
     and a.memo.sent[-1].get("category") == "Meals" and "team lunch" in a.memo.sent[-1].get("notes", "").lower(),
     setup=lambda a: setattr(a, "memo", desk.Site(office.EXPENSES)), undo=lambda a: a.memo.close(), limit=120)


# ---- Conversations: a second request while the first runs, or after it

def stopped_typing(a):
    """The agent made no more input from three seconds after it was told to stop."""
    lines = len([line for line in desk.textedit().splitlines() if line.strip()])
    return lines < 30 and not [when for when, _, who in a.watch.rows() if who == a.agent_pid and when > a.sent + 3]


def bigger(a):
    size = desk.osa('tell application "TextEdit" to get size of paragraph 1 of document 1')
    return size.replace(".", "").isdigit() and float(size) > 14


task("add_while_running", "talk", "Open Calculator and compute {n} times 12.", None,
     [Turn("Then also open TextEdit and make a new document.",
           lambda a: calculator(lambda n: n * 12)(a) and desk.windows().get("TextEdit", set()) > a.windows.get("TextEdit", set()), after=2)])
task("stop_while_running", "talk", "Open TextEdit, make a new document, and type the numbers from one to thirty, one per line, each as its own step.", None,
     [Turn("Stop, that is enough.", stopped_typing, after=6)])
task("correct_while_running", "talk", "Create a new folder on the Desktop named Alpha {n}.", None,
     [Turn("Sorry, name it Beta {n} instead.", lambda a: is_folder("Beta {n}")(a) and not is_folder("Alpha {n}")(a), after=1.5)])
task("change_haiku", "talk", "Open TextEdit, make a new document, and write a short haiku about autumn.", None,
     [Turn("Actually make it about winter instead, and make the text much bigger.", bigger, after=6)], limit=120)
task("dark_and_back", "talk", "帮我切换一下，系统的深色浅色模式。", lambda a: not desk.dark(),
     [Turn("算了，再切回来吧。", lambda a: desk.dark())], setup=dark(True), undo=dark_back)
task("browse_news", "talk", "帮我看看今天有什么科技新闻。", remember_page,
     [Turn("打开第二条。", lambda a: desk.chrome() != a.memo), Turn("往下翻一翻。"), Turn("回到上一页。")], setup=BLANK, limit=60)
task("outline", "talk", "打开文本编辑，新建一个文档，写一份明天周会的提纲。", lambda a: len(desk.textedit()) > 40,
     [Turn("再加一条，预算讨论。", documents("预算讨论")), Turn("标题改成周会提纲。", documents("周会提纲")),
      Turn("保存到桌面，文件名叫周会提纲 {n}。", lambda a: bool(list(DESKTOP.glob(f"周会提纲*{a.n}*"))))], limit=90)
task("book_choices", "talk", "帮我找一本大模型相关的书。", None,
     [Turn("换一本。"), Turn("再换一本，要英文的。"), Turn("好了，先这样吧。")], setup=BLANK, limit=60)


# ---- Personal: these show or change the owner's own notes, reminders and calendar. Never run unless asked for by name.

task("grocery_note", "personal", "Open Notes and create a new note titled Grocery list {n} with milk, eggs and bread on separate lines.",
     screen("Notes", "Grocery list {n}", "eggs"), leaves="a note")
task("research_note", "personal", "In Chrome, look up the population of Tokyo on Wikipedia, then open Notes and write a new note titled Tokyo {n} that contains that number.",
     lambda a: screen("Notes", "Tokyo {n}")(a) and bool(re.search(r"1[34][.,\d]", desk.shown("Notes"))), limit=180, leaves="a note")
task("tip_note", "personal", "Open Calculator and work out fifteen percent of two hundred and forty, then put the result into a new note in Notes titled Tip {n}.",
     screen("Notes", "Tip {n}", "36"), limit=150, leaves="a note")
task("change_note", "personal", "打开备忘录，新建一条笔记，写上 {n} 明天下午三点开会。", None,
     [Turn("不对，改成四点。", lambda a: bool(re.search(r"四点|4\s*点", desk.shown("Notes"))), after=2)], leaves="a note")
task("weather_note", "personal", "帮我查一下，明天上海的天气，然后记到备忘录里。", None,
     [Turn("不对，查北京的。", after=16), Turn("顺便把后天的也加上。")], limit=120, leaves="a note")
task("reminder", "personal", "Open Reminders and add a reminder to call the dentist about {n}.", screen("Reminders", "{n}"), leaves="a reminder")
task("sticky", "personal", "打开便笺（Stickies），新建一张便签，写上 hello live {n}。", screen("Stickies", "hello live {n}"), leaves="a sticky note")
task("next_month", "personal", "Open Calendar and switch to the month view, then go to next month.")
task("meetings", "personal", "帮我看一下，我今天有哪些会？", None, [Turn("那明天呢？")])


# ---- Office: long work on files

def opened(make, app="wpsoffice"):
    """Makes the files of the case and opens the one to work on."""
    def setup(a):
        desk.run("open", "-a", app, make(a.n)) if app else make(a.n)
        time.sleep(6 if app else 0)
    return setup


def prize(a):
    desk.run("open", office.make_prize(a.n))
    a.memo = desk.Site(office.prize_page())


def lab(a):
    path = office.make_report(a.n)
    desk.run("open", "-a", "wpsoffice", path)
    time.sleep(6)
    desk.run("open", os.path.join(os.path.dirname(path), "experimental_record.pdf"))
    time.sleep(2)


def scored(check):
    def score(a):
        result = check(a.n) if a.memo is None else check(a.n, a.memo.sent)
        a.why = result.get("why")
        return result["score"]
    return score


WPS = ["wpsoffice"]
LONG = 600
task("sum_column", "office", "Open sales-{n}.csv on my Desktop in Numbers, add a column named Total with each region's sum of Q1 to Q4, and export the table as sales-{n}-total.csv on the Desktop.",
     lambda a: all(w in desk.read(DESKTOP / f"sales-{a.n}-total.csv").replace('"', "").replace(",5,240", ",5240") for w in ("Total", "5240", "4100", "6130")),
     setup=lambda a: (DESKTOP / f"sales-{a.n}.csv").write_text(office.SALES), limit=420, needs=["Numbers"], leaves="a spreadsheet in Numbers")
task("clean_table", "office", "桌面上有个 sales-{n}.csv，是各地区四个季度的销售额，里面有几处数据明显录错了（比如多打了零、负数）。用表格软件打开它，把错的数改成合理的值，加一列全年合计和一行各季度合计，再做一个按地区的全年合计柱状图，最后另存为桌面上的 sales-{n}-fixed.xlsx。",
     scored(office.check_table), setup=lambda a: (DESKTOP / f"sales-{a.n}.csv").write_text(office.WRONG_SALES), limit=LONG, needs=WPS, leaves="a tab in WPS")
task("make_slides", "office", "用 WPS 做一份 5 页的幻灯片，主题是『远程办公的利与弊』：第 1 页标题页，第 2 页三条优点，第 3 页三条缺点，第 4 页放一个两列的对比表格，第 5 页总结。每页都要有标题。做完保存到桌面，文件名 remote-{n}.pptx。",
     scored(office.check_remote), limit=LONG, needs=WPS, leaves="a tab in WPS")
task("blog", "office", "在桌面上建一个叫 blog-{n} 的 Hexo 博客，新写一篇标题是 Hello Live 的文章，正文随便写两段，然后在本地把站点跑起来，用 Chrome 打开看到这篇文章为止。",
     lambda a: bool(list(DESKTOP.glob(f"blog-{a.n}/source/_posts/*ello*ive*"))) and "localhost" in desk.chrome_urls().replace("127.0.0.1", "localhost"), limit=LONG)
task("table_3d", "office", "打开 Blender，新建一个场景：一张桌子（一个桌面加四条腿，用立方体缩放拼出来），桌面上放一个球。做完把工程保存到桌面，文件名 table-{n}.blend。",
     lambda a: None if (DESKTOP / f"table-{a.n}.blend").exists() else False, limit=LONG, needs=["Blender"])
# The five below stand in for the kind of long office work in OSWorld on which an earlier version of this engine failed.
# Files, wording and grading are our own and small. They are not OSWorld tasks and give no OSWorld score.
task("prize_form", "office", "We are giving out prizes at the New Year's Eve party. The rules are in prize-items-{n}.pdf on the Desktop. Work out the plan from them, fill in the form that is open in Chrome, and submit it.",
     scored(office.check_prize), setup=prize, undo=lambda a: a.memo.close(), limit=LONG)
task("roll_forward", "office", "Make the Q4 liability valuation in the Valuation_Reporting_{n} folder on the Desktop. Follow the layout of the Q3 model in 2024_Q3. The Q4 spot rates, which now also have 2 and 5 years, and the seven Q4 products A to G are in 2024_Q4/Market_Q4.xlsx. Use formulas for the discount factors, the BEL and the totals, and include all seven products. Save it as BEL_Cal_vFinal.xlsx in 2024_Q4.",
     scored(office.check_rollfwd), setup=opened(office.make_rollfwd, app=None), limit=LONG, needs=WPS, leaves="a tab in WPS")
task("lab_report", "office", "Fill in the Young's modulus lab report in the Lab_{n} folder on the Desktop, using the data in experimental_record.pdf. Keep its sections, instructions and tables. Put a graph of b_i against F_i with a straight fit through zero in the graph section, and save the report in place.",
     scored(office.check_report), setup=lab, limit=LONG, needs=WPS, leaves="a tab in WPS")
task("fix_slide", "office", "Fix the first slide of AXE_Task_{n}.pptx on the Desktop. Move its three text boxes into the white area at the top right, from top to bottom: title, body text, quote. They must fit inside the white area and must not overlap. Then give the title the same color as the A in the AXE logo. Save the file.",
     scored(office.check_slides), setup=opened(office.make_slides), limit=LONG, needs=WPS, leaves="a tab in WPS")
task("relativity_deck", "office", "special_relativity_{n}.pptx on the Desktop is open in WPS. On slide 2, add the formula Δt = Δt'/√(1-v²/c²) large and bold at the bottom, as a real equation object and not as plain text. On slide 3, add a half-transparent gray rectangle over the whole slide with the words Something's wrong…… in large bold white, which appears on a click. Leave the other slides as they are, and save the file.",
     scored(office.check_deck), setup=opened(office.make_deck), limit=LONG, needs=WPS, leaves="a tab in WPS")
