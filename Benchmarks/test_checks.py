#!/usr/bin/env python3
# /// script
# requires-python = ">=3.11"
# dependencies = ["openpyxl", "python-docx", "python-pptx", "reportlab"]
# ///
"""The checks of the office tasks, tried on files alone: no app, no agent, no input. Run: uv run Benchmarks/test_checks.py

Untouched files must not pass, and a finished file must. Works in a temporary folder."""
import tempfile
import unittest
import zipfile
from pathlib import Path

import office


class Checks(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.desk = Path(folder.name)
        old, office.DESK = office.DESK, folder.name
        self.addCleanup(setattr, office, "DESK", old)

    def test_untouched_files_do_not_pass(self):
        for make, check in [(office.make_rollfwd, office.check_rollfwd), (office.make_report, office.check_report),
                            (office.make_slides, office.check_slides), (office.make_deck, office.check_deck)]:
            make("1")
            self.assertEqual(check("1")["score"], 0, check.__name__)
        self.assertEqual(office.check_prize("1", [])["score"], 0)
        self.assertEqual(office.check_table("1")["score"], 0)
        self.assertEqual(office.check_remote("1")["score"], 0)

    def test_prize(self):
        office.make_prize("1")
        form = {"total": "570"}
        for (tier, count), item in zip(office.TIERS, office.prize_answer()):
            key = tier.lower().replace(" ", "_")
            form |= {key: item, key + "_qty": str(count)}
        self.assertEqual(office.check_prize("1", [form])["score"], 1)
        self.assertLess(office.check_prize("1", [form | {"total": "500"}])["score"], 1)

    def test_table(self):
        from openpyxl import Workbook
        from openpyxl.chart import BarChart, Reference
        book = Workbook()
        sheet = book.active
        sheet.append(["Region", "Q1", "Q2", "Q3", "Q4", "Total"])
        for region, values in office.FIXED.items():
            sheet.append([region, *values, sum(values)])
        sheet.append(["Total", *[sum(column) for column in zip(*office.FIXED.values())]])
        book.save(self.desk / "sales-1-fixed.xlsx")
        self.assertEqual(office.check_table("1"), {"score": 0.75, "why": ["chart"]})
        chart = BarChart()
        chart.add_data(Reference(sheet, min_col=6, min_row=1, max_row=6), titles_from_data=True)
        sheet.add_chart(chart, "H2")
        book.save(self.desk / "sales-1-fixed.xlsx")
        self.assertEqual(office.check_table("1")["score"], 1)

    def test_remote(self):
        from pptx import Presentation
        from pptx.util import Inches
        deck = Presentation()
        for i in range(5):
            slide = deck.slides.add_slide(deck.slide_layouts[5])
            slide.shapes.title.text = f"Slide {i}"
            if i == 3:
                slide.shapes.add_table(3, 2, Inches(1), Inches(2), Inches(6), Inches(2))
        deck.save(self.desk / "remote-1.pptx")
        self.assertEqual(office.check_remote("1")["score"], 1)

    def test_slide(self):
        from pptx import Presentation
        from pptx.dml.color import RGBColor
        from pptx.util import Inches
        path = office.make_slides("1")
        deck = Presentation(path)
        for shape in deck.slides[0].shapes:
            row = ["Title", "Body", "Quote"].index(shape.name) if shape.name in ("Title", "Body", "Quote") else None
            if row is not None:
                shape.left, shape.top, shape.width, shape.height = Inches(7.2), Inches(0.6 + row), Inches(5), Inches(0.8)
            if row == 0:
                shape.text_frame.paragraphs[0].runs[0].font.color.rgb = RGBColor(*office.LOGO_RED)
        deck.save(path)
        self.assertEqual(office.check_slides("1")["score"], 1)

    def test_roll_forward_needs_formulas(self):
        from openpyxl import Workbook
        office.make_rollfwd("1")
        book = Workbook()
        book.active["A1"] = sum(cash / (1 + office.Q4_SPOT[term]) ** term for _, cash, term in office.Q4_PRODUCTS)
        book.save(self.desk / "Valuation_Reporting_1/2024_Q4/BEL_Cal_vFinal.xlsx")
        self.assertEqual(office.check_rollfwd("1")["score"], 0.6)

    def test_deck(self):
        path = Path(office.make_deck("1"))
        parts = {}
        with zipfile.ZipFile(path) as z:
            parts = {name: z.read(name) for name in z.namelist()}
        parts["ppt/slides/slide2.xml"] += b"<!-- <m:oMath/> -->"
        parts["ppt/slides/slide3.xml"] += b"<!-- Something's wrong alpha FFFFFF <p:timing> -->"
        with zipfile.ZipFile(path, "w") as z:
            for name, body in parts.items():
                z.writestr(name, body)
        self.assertEqual(office.check_deck("1")["score"], 1)


if __name__ == "__main__":
    unittest.main()
