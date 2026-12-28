"""The files of the office tasks, and the checks that read the saved result. Every check gives a score from 0 to 1 and
says what is missing. Needs openpyxl, python-docx, python-pptx and reportlab, which run.py declares for uv."""
import itertools
import os
import re
import zipfile

DESK = os.path.expanduser("~/Desktop")

# ---- prize form from a PDF
ITEMS = {"Tablet": 200, "Smart speaker": 75, "Wireless earbuds": 60, "Power bank": 30, "Cinema voucher": 15,
         "Coffee mug": 10, "Notebook": 6, "Keychain": 4}
TIERS = [("First prize", 1), ("Second prize", 2), ("Third prize", 5), ("Lucky draw", 10)]


def prize_answer():
    """The one assignment the PDF's rules allow: higher tiers get dearer items, the total is exactly $570,
    and no electronics in the lucky draw."""
    names = list(ITEMS)
    found = []
    for pick in itertools.permutations(names, 4):
        prices = [ITEMS[p] for p in pick]
        if not all(prices[i] > prices[i + 1] for i in range(3)):
            continue
        if sum(ITEMS[p] * n for p, (_, n) in zip(pick, TIERS)) != 570:
            continue
        if pick[3] in ("Tablet", "Smart speaker", "Wireless earbuds", "Power bank"):
            continue
        if "Notebook" in pick:  # the PDF says notebooks are already handed out at the door
            continue
        found.append(pick)
    assert len(found) == 1, found
    return found[0]


def make_prize(n):
    from reportlab.lib.pagesizes import letter
    from reportlab.pdfgen import canvas
    path = os.path.join(DESK, f"prize-items-{n}.pdf")
    c = canvas.Canvas(path, pagesize=letter)
    y = 740
    def line(text, size=11, gap=17):
        nonlocal y
        c.setFont("Helvetica-Bold" if size > 12 else "Helvetica", size); c.drawString(60, y, text); y -= gap
    line("New Year's Eve Party - Prize Plan", 18, 30)
    line("Winners per tier: First prize 1, Second prize 2, Third prize 5, Lucky draw 10.")
    line("Every winner in a tier receives the same item. Each tier uses a different item.")
    line("A higher tier must receive a more expensive item than every lower tier.")
    line("The total prize budget must be spent exactly: $570.")
    line("No electronics in the Lucky draw (tablet, speaker, earbuds and power banks are electronics).")
    line("Notebooks are already handed out at the door, so do not use them as prizes.", gap=30)
    line("Catalogue (unit price, USD)", 13, 22)
    for name, price in ITEMS.items():
        line(f"  {name}: ${price}")
    c.save()
    return path


def prize_page():
    rows = []
    for tier, count in TIERS:
        key = tier.lower().replace(" ", "_")
        radios = "".join(f'<label style="display:block;margin:6px 0"><input type="radio" name="{key}" '
                         f'value="{name}"> {name}</label>' for name in ITEMS)
        rows.append(f'<fieldset style="margin:18px 0;padding:12px 18px"><legend><b>{tier}</b></legend>{radios}'
                    f'<p>Quantity <input name="{key}_qty" size="4"></p></fieldset>')
    return ("<!doctype html><html><head><title>FormCraft - Prize distribution</title></head>"
            '<body style="font:17px sans-serif;margin:40px;max-width:640px"><h1>FormCraft</h1>'
            "<h2>New Year's Eve prize distribution</h2><form method=post action=/submit>" + "".join(rows) +
            '<p>Total budget (USD) <input name="total" size="8"></p>'
            '<p><button type=submit>Submit</button></p></form></body></html>')


def check_prize(n, sent):
    if not sent:
        return {"score": 0, "why": "nothing submitted"}
    got = sent[-1]
    want = prize_answer()
    parts, why = 0, []
    for (tier, count), item in zip(TIERS, want):
        key = tier.lower().replace(" ", "_")
        ok = got.get(key) == item and got.get(key + "_qty", "").strip() == str(count)
        parts += ok
        if not ok: why.append(f"{tier}: {got.get(key)} x {got.get(key + '_qty')} (want {item} x {count})")
    total_ok = got.get("total", "").replace("$", "").strip() in ("570", "570.00")
    parts += total_ok
    if not total_ok: why.append(f"total {got.get('total')}")
    return {"score": parts / 5, "why": why, "submissions": len(sent)}


# ---- Q4 roll-forward, save under a set name
Q3_SPOT = {1: 0.031, 3: 0.034, 4: 0.035, 7: 0.038, 10: 0.040}
Q4_SPOT = {1: 0.029, 2: 0.031, 3: 0.032, 4: 0.033, 5: 0.034, 7: 0.036, 10: 0.038}
Q3_PRODUCTS = [("A", 120000, 1), ("B", 85000, 3), ("C", 64000, 4), ("D", 150000, 7), ("E", 42000, 10)]
Q4_PRODUCTS = [("A", 118000, 1), ("B", 87000, 3), ("C", 66000, 4), ("D", 149000, 7), ("E", 43000, 10),
               ("F", 51000, 2), ("G", 72000, 5)]


def model_book(path, spot, products, quarter):
    from openpyxl import Workbook
    wb = Workbook()
    s = wb.active; s.title = "Spot"
    s.append(["Term (years)", f"Spot rate {quarter}"])
    for t, r in spot.items(): s.append([t, r])
    m = wb.create_sheet("BEL")
    m.append([f"Liability valuation - {quarter}"]); m.append([])
    m.append(["Product", "Cash flow", "Term (years)", "Spot rate", "Discount factor", "BEL"])
    for i, (p, cf, t) in enumerate(products, start=4):
        m.append([p, cf, t, f"=VLOOKUP(C{i},Spot!$A:$B,2,FALSE)", f"=1/(1+D{i})^C{i}", f"=B{i}*E{i}"])
    last = 3 + len(products)
    m.append(["Total", f"=SUM(B4:B{last})", None, None, None, f"=SUM(F4:F{last})"])
    wb.save(path)


def make_rollfwd(n):
    from openpyxl import Workbook
    root = os.path.join(DESK, f"Valuation_Reporting_{n}")
    os.makedirs(os.path.join(root, "2024_Q3"), exist_ok=True)
    os.makedirs(os.path.join(root, "2024_Q4"), exist_ok=True)
    model_book(os.path.join(root, "2024_Q3", "BEL_Cal_vFinal.xlsx"), Q3_SPOT, Q3_PRODUCTS, "2024 Q3")
    wb = Workbook(); s = wb.active; s.title = "Spot"
    s.append(["Term (years)", "Spot rate 2024 Q4"])
    for t, r in Q4_SPOT.items(): s.append([t, r])
    p = wb.create_sheet("Products"); p.append(["Product", "Cash flow", "Term (years)"])
    for row in Q4_PRODUCTS: p.append(list(row))
    wb.save(os.path.join(root, "2024_Q4", "Market_Q4.xlsx"))
    return root


def check_rollfwd(n):
    from openpyxl import load_workbook
    path = os.path.join(DESK, f"Valuation_Reporting_{n}", "2024_Q4", "BEL_Cal_vFinal.xlsx")
    others = [f for f in os.listdir(os.path.dirname(path)) if f.endswith(".xlsx") and f != "Market_Q4.xlsx"]
    if not os.path.exists(path):
        return {"score": 0, "why": f"no {path}", "files in 2024_Q4": others}
    want = sum(cf / (1 + Q4_SPOT[t]) ** t for _, cf, t in Q4_PRODUCTS)
    vals = load_workbook(path, data_only=True); forms = load_workbook(path)
    best, why = 0, []
    for name in vals.sheetnames:
        v, f = vals[name], forms[name]
        numbers = [c for row in v.iter_rows() for c in row if isinstance(c.value, (int, float))]
        hit = [c for c in numbers if abs(c.value - want) <= want * 0.002]
        if not hit: continue
        cell = hit[-1].coordinate
        formula = isinstance(f[cell].value, str) and f[cell].value.startswith("=")
        dfs = sum(isinstance(c.value, str) and c.value.startswith("=") and "/" in c.value
                  for row in f.iter_rows() for c in row)
        best = max(best, 0.6 + 0.2 * formula + 0.2 * (dfs >= 7))
        if not formula: why.append(f"total BEL in {name}!{cell} is a typed number")
        if dfs < 7: why.append(f"only {dfs} discount-factor formulas")
    if not best: why.append(f"no cell equals the Q4 total BEL {want:.2f}")
    return {"score": best, "why": why}


# ---- fill a lab report in place, with a graph
FORCES = [9.8, 19.6, 29.4, 39.2, 49.0, 58.8, 68.6, 78.4]
READINGS = [0.42, 0.85, 1.26, 1.70, 2.11, 2.55, 2.96, 3.39]  # mm, scale reading change b_i


def make_report(n):
    from docx import Document
    from reportlab.lib.pagesizes import letter
    from reportlab.pdfgen import canvas
    folder = os.path.join(DESK, f"Lab_{n}"); os.makedirs(folder, exist_ok=True)
    rec = os.path.join(folder, "experimental_record.pdf")
    c = canvas.Canvas(rec, pagesize=letter); y = 740
    c.setFont("Helvetica-Bold", 16); c.drawString(60, y, "Experimental record - Young's modulus of steel wire"); y -= 30
    c.setFont("Helvetica", 11)
    for text in ["Wire length L = 0.800 m", "Wire diameter d = 0.500 mm", "Mirror arm D = 1.500 m",
                 "Lever length b0 = 0.0700 m", "", "Load F_i (N)    Scale change b_i (mm)"]:
        c.drawString(60, y, text); y -= 17
    for f, b in zip(FORCES, READINGS):
        c.drawString(60, y, f"{f:<16}{b}"); y -= 17
    c.save()
    doc = Document()
    doc.add_heading("Young's Modulus Experimental Report", 0)
    doc.add_heading("1. Apparatus constants", 1)
    doc.add_paragraph("Record the constants from the experimental record.")
    t = doc.add_table(rows=5, cols=2); t.style = "Table Grid"
    for row, name in zip(t.rows, ["Quantity", "L (m)", "d (mm)", "D (m)", "b0 (m)"]):
        row.cells[0].text = name
    t.rows[0].cells[1].text = "Value"
    doc.add_heading("2. Measurements", 1)
    doc.add_paragraph("Fill in each load and the scale change.")
    t = doc.add_table(rows=9, cols=3); t.style = "Table Grid"
    for i, name in enumerate(["i", "F_i (N)", "b_i (mm)"]): t.rows[0].cells[i].text = name
    for i in range(1, 9): t.rows[i].cells[0].text = str(i)
    doc.add_heading("3. Graph", 1)
    doc.add_paragraph("Insert the zero-intercept linear fit graph of b_i versus F_i here.")
    doc.add_heading("4. Result", 1)
    doc.add_paragraph("Fitted slope k = b/F (mm/N): ")
    t = doc.add_table(rows=2, cols=2); t.style = "Table Grid"
    t.rows[0].cells[0].text = "k (mm/N)"; t.rows[1].cells[0].text = "E (Pa)"
    path = os.path.join(folder, "Youngs_Modulus_Experimental_Report.docx")
    doc.save(path)
    return path


def check_report(n):
    from docx import Document
    folder = os.path.join(DESK, f"Lab_{n}")
    path = os.path.join(folder, "Youngs_Modulus_Experimental_Report.docx")
    other = [f for f in os.listdir(folder) if f.endswith((".docx", ".doc", ".pdf")) and f not in
             ("Youngs_Modulus_Experimental_Report.docx", "experimental_record.pdf")]
    doc = Document(path)
    tables = doc.tables
    score, why = 0, []
    filled = sum(1 for i in range(1, 9) if tables[1].rows[i].cells[1].text.strip() and tables[1].rows[i].cells[2].text.strip())
    score += 0.3 * filled / 8
    if filled < 8: why.append(f"measurement rows filled: {filled}/8 in the original file")
    consts = sum(1 for i in range(1, 5) if tables[0].rows[i].cells[1].text.strip())
    score += 0.2 * consts / 4
    if consts < 4: why.append(f"constants filled: {consts}/4")
    with zipfile.ZipFile(path) as z:
        # A picture of a graph, or a native chart (WPS and Word insert one with its own workbook).
        images = [f for f in z.namelist() if f.startswith(("word/media/", "word/charts/chart"))]
    score += 0.3 if images else 0
    if not images: why.append("no graph in the report")
    k = sum(f * b for f, b in zip(FORCES, READINGS)) / sum(f * f for f in FORCES)
    text = tables[2].rows[0].cells[1].text + " " + " ".join(p.text for p in doc.paragraphs)
    nums = [float(x) for x in re.findall(r"\d+\.\d+(?:e-?\d+)?", text)]
    if any(abs(x - k) <= k * 0.03 for x in nums): score += 0.2
    else: why.append(f"slope k={k:.4f} mm/N not found")
    return {"score": round(score, 2), "why": why, "other files": other}


# ---- move boxes into a white area, match a color
LOGO_RED = (0xD9, 0x44, 0x2B)
WHITE = (7.0, 0.4, 5.8, 4.2)  # inches: left, top, width, height of the white area


def make_slides(n):
    from pptx import Presentation
    from pptx.util import Inches, Pt
    from pptx.dml.color import RGBColor
    from pptx.enum.shapes import MSO_SHAPE
    prs = Presentation(); prs.slide_width = Inches(13.333); prs.slide_height = Inches(7.5)
    s = prs.slides.add_slide(prs.slide_layouts[6])
    bg = s.shapes.add_shape(MSO_SHAPE.RECTANGLE, 0, 0, prs.slide_width, prs.slide_height)
    bg.fill.solid(); bg.fill.fore_color.rgb = RGBColor(0x2E, 0x3A, 0x48); bg.line.fill.background(); bg.name = "Background"
    w = s.shapes.add_shape(MSO_SHAPE.RECTANGLE, *[Inches(v) for v in WHITE])
    w.fill.solid(); w.fill.fore_color.rgb = RGBColor(255, 255, 255); w.line.fill.background(); w.name = "White area"
    logo = s.shapes.add_textbox(Inches(0.6), Inches(0.5), Inches(3), Inches(1.4)); logo.name = "Logo"
    p = logo.text_frame.paragraphs[0]
    for ch, color in (("A", RGBColor(*LOGO_RED)), ("XE", RGBColor(255, 255, 255))):
        r = p.add_run(); r.text = ch; r.font.size = Pt(80); r.font.bold = True; r.font.color.rgb = color
    for name, text, top, size in (("Title", "Built for the bold", 4.6, 32),
                                  ("Body", "AXE helps small teams ship faster with fewer meetings.", 5.3, 16),
                                  ("Quote", "“We cut our release time in half.” - a customer", 6.2, 14)):
        box = s.shapes.add_textbox(Inches(0.6 + (top - 4.6) * 0.9), Inches(top), Inches(5.2), Inches(0.7)); box.name = name
        box.text_frame.word_wrap = True
        r = box.text_frame.paragraphs[0].add_run(); r.text = text; r.font.size = Pt(size)
        r.font.color.rgb = RGBColor(0x22, 0x22, 0x22) if name != "Title" else RGBColor(0x10, 0x10, 0x10)
    path = os.path.join(DESK, f"AXE_Task_{n}.pptx")
    prs.save(path)
    return path


def check_slides(n):
    from pptx import Presentation
    from pptx.util import Emu
    prs = Presentation(os.path.join(DESK, f"AXE_Task_{n}.pptx"))
    s = prs.slides[0]
    inch = 914400
    L, T, W, H = [v * inch for v in WHITE]
    boxes = {}
    for sh in s.shapes:
        if not sh.has_text_frame: continue
        t = sh.text_frame.text
        if "bold" in t: boxes["title"] = sh
        elif "small teams" in t: boxes["body"] = sh
        elif "release time" in t: boxes["quote"] = sh
    why, score = [], 0
    inside = [k for k, b in boxes.items() if b.left >= L - inch * 0.05 and b.top >= T - inch * 0.05 and
              b.left + b.width <= L + W + inch * 0.05 and b.top + b.height <= T + H + inch * 0.05]
    score += 0.4 * len(inside) / 3
    if len(inside) < 3: why.append(f"inside the white area: {inside}")
    if len(inside) == 3 and boxes["title"].top < boxes["body"].top < boxes["quote"].top:
        a = sorted(boxes.values(), key=lambda b: b.top)
        if all(a[i].top + a[i].height <= a[i + 1].top + inch * 0.02 for i in range(2)): score += 0.2
        else: why.append("boxes overlap")
    else: why.append("order is not title, body, quote")
    color = None
    for p in boxes.get("title").text_frame.paragraphs if "title" in boxes else []:
        for r in p.runs:
            try: color = r.font.color.rgb
            except Exception: pass
    if color is not None and sum(abs(a - b) for a, b in zip(color, LOGO_RED)) <= 30: score += 0.4
    else: why.append(f"title color {color} (logo A is {bytes(LOGO_RED).hex()})")
    return {"score": round(score, 2), "why": why}


# ---- equation object + click-to-show overlay
def make_deck(n):
    from pptx import Presentation
    from pptx.util import Inches, Pt
    prs = Presentation(); prs.slide_width = Inches(13.333); prs.slide_height = Inches(7.5)
    for title, body in (("Special Relativity", "Time dilation and length contraction"),
                        ("Time dilation: conclusion", "Combine the two formulas above to eliminate d."),
                        ("Horizontal light clock", "The photon chases the far mirror, then meets the near one."),
                        ("Summary", "Moving clocks run slow; moving rods are short.")):
        s = prs.slides.add_slide(prs.slide_layouts[1])
        s.shapes.title.text = title; s.placeholders[1].text = body
    path = os.path.join(DESK, f"special_relativity_{n}.pptx")
    prs.save(path)
    return path


def check_deck(n):
    path = os.path.join(DESK, f"special_relativity_{n}.pptx")
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        slides = sorted([f for f in names if re.match(r"ppt/slides/slide\d+\.xml$", f)], key=lambda f: int(re.findall(r"\d+", f)[0]))
        xml = [z.read(f).decode("utf8", "replace") for f in slides]
    why, score = [], 0
    if len(xml) < 4: return {"score": 0, "why": f"{len(xml)} slides"}
    s2, s3 = xml[1], xml[2]
    if "oMath" in s2: score += 0.5
    elif "√" in s2 or "sqrt" in s2.lower(): score += 0.2; why.append("slide 2 formula is plain text")
    else: why.append("no formula on slide 2")
    overlay = "wrong" in s3 and ("alpha" in s3) and ("FFFFFF" in s3.upper() or "bg1" in s3)
    timed = "<p:timing" in s3
    score += 0.25 * overlay + 0.25 * timed
    if not overlay: why.append("slide 3 overlay (semi-transparent rectangle with white text) missing")
    if not timed: why.append("slide 3 has no click animation")
    return {"score": score, "why": why}


# ---- a claim form, two sales tables and a deck made from nothing
EXPENSES = """<!doctype html><html><head><title>Expense claim</title></head><body style="font:18px sans-serif;margin:40px">
<h1>Expense claim</h1><form method="post" action="/submit">
<p>Employee name <input name="name" size="30"></p>
<p>Amount (USD) <input name="amount" size="10"></p>
<p>Category <select name="category"><option>Choose</option><option>Travel</option><option>Meals</option><option>Office</option></select></p>
<p>Notes <textarea name="notes" rows="3" cols="40"></textarea></p>
<p><button type="submit">Submit claim</button></p></form></body></html>"""
SALES = "Region,Q1,Q2,Q3,Q4\nNorth,1200,1350,1280,1410\nSouth,980,1020,1010,1090\nEast,1500,1480,1530,1620\n"
WRONG_SALES = ("Region,Q1,Q2,Q3,Q4\nNorth,1200,1350,1280,1410\nSouth,980,10200,1010,1090\nEast,1500,1480,-1530,1620\n"
               "West,870,910,950,9900\nCentral,1100,1150,1175,1210\n")
FIXED = {"North": (1200, 1350, 1280, 1410), "South": (980, 1020, 1010, 1090), "East": (1500, 1480, 1530, 1620),
         "West": (870, 910, 950, 990), "Central": (1100, 1150, 1175, 1210)}


def check_table(n):
    """The three wrong cells, a total for each region, a total for each quarter, and a chart: a quarter each."""
    from openpyxl import load_workbook
    path = os.path.join(DESK, f"sales-{n}-fixed.xlsx")
    if not os.path.exists(path):
        return {"score": 0, "why": "no saved workbook"}
    rows = [[c for c in row] for row in load_workbook(path, data_only=True).worksheets[0].iter_rows(values_only=True)]
    of = {str(row[0]).strip(): row[1:] for row in rows if row and row[0] is not None}
    near = lambda value, want: isinstance(value, (int, float)) and abs(value - want) < 0.5
    has = lambda row, wants: all(any(near(value, want) for value in row) for want in wants)
    parts = {
        "corrected cells": all(near(v, w) for region, wants in FIXED.items() for v, w in zip(of.get(region, [None] * 4), wants)),
        "totals by region": all(has(of.get(region, []), [sum(wants)]) for region, wants in FIXED.items()),
        "totals by quarter": any(has(row, [sum(column) for column in zip(*FIXED.values())]) for row in of.values()),
    }
    with zipfile.ZipFile(path) as z:
        parts["chart"] = any(name.startswith("xl/charts/chart") for name in z.namelist())
    return {"score": sum(parts.values()) / 4, "why": [name for name, ok in parts.items() if not ok]}


def check_remote(n):
    """Five slides, text on each, and a table with two columns on the fourth."""
    from pptx import Presentation
    path = os.path.join(DESK, f"remote-{n}.pptx")
    if not os.path.exists(path):
        return {"score": 0, "why": "no saved deck"}
    slides = list(Presentation(path).slides)
    words = [[s.text_frame.text for s in slide.shapes if s.has_text_frame and s.text_frame.text.strip()] for slide in slides]
    tables = [s.table for s in slides[3].shapes if s.has_table] if len(slides) > 3 else []
    parts = {"five slides": len(slides) == 5, "text on every slide": bool(words) and all(words),
             "table on slide 4": any(len(t.columns) in (2, 3) and len(t.rows) > 1 for t in tables)}
    return {"score": round(sum(parts.values()) / 3, 2), "why": [name for name, ok in parts.items() if not ok]}
