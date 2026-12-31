# -*- coding: utf-8 -*-
"""Xuất file Excel (1 file 2 sheet, số chết + SUM dòng tổng) và file Word chuẩn Nghị định 30/2020/NĐ-CP."""

import io
import math
from typing import Dict, Any, List

import openpyxl
from openpyxl.styles import Font, Alignment, Border, Side, PatternFill
from openpyxl.utils import get_column_letter

from docx import Document
from docx.shared import Mm, Pt, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.table import WD_TABLE_ALIGNMENT, WD_ALIGN_VERTICAL
from docx.oxml import OxmlElement, parse_xml
from docx.oxml.ns import qn, nsdecls

from vietnamese_num import number_to_vietnamese_words


def _to_int(val) -> int:
    try:
        return int(round(float(val or 0)))
    except (TypeError, ValueError):
        return 0


def _fmt_dot(n: int) -> str:
    return f"{_to_int(n):,}".replace(",", ".")


def compute_gdd(travelers: List[Dict[str, Any]], include: bool = True) -> Dict[str, Any]:
    groups: Dict[tuple, Dict[str, Any]] = {}
    total = 0
    total_days = 0.0

    for t in travelers:
        try:
            days = float(t.get("days") or 0)
        except (TypeError, ValueError):
            days = 0.0
        rate = _to_int(t.get("rate") or 0)
        total += int(round(days * rate))
        total_days += days
        key = (days, rate)
        if key not in groups:
            groups[key] = {"count": 0, "days": days, "rate": rate}
        groups[key]["count"] += 1

    sorted_groups = sorted(groups.values(), key=lambda g: (g["days"], g["rate"]))
    lines = []
    for g in sorted_groups:
        d_str = str(int(g["days"])) if float(g["days"]).is_integer() else str(g["days"])
        lines.append(f"({g['count']}ngx{d_str}x{_fmt_dot(g['rate'])})")

    if lines:
        desc = f"Giấy đi đường {lines[0]}" + ("\n" + "\n".join(lines[1:]) if len(lines) > 1 else "")
    else:
        desc = "Giấy đi đường"

    return {
        "include": bool(include),
        "total": total,
        "total_days": total_days,
        "count": len(travelers),
        "desc": desc,
        "groups": sorted_groups,
    }


# =====================================================================
# 1. EXCEL EXPORTER (1 FILE — 2 SHEETS: BK_An_Uong & BK_Cong_Tac_Phi)
# =====================================================================
def _build_bk_sheet(
    ws,
    meta: Dict[str, Any],
    unit_name: str,
    doc_date: str,
    rows: List[Dict[str, Any]],
    travelers_ref: List[Dict[str, Any]] = None,
):
    font_name = "Times New Roman"

    f_company = Font(name=font_name, size=11, bold=True)
    f_unit = Font(name=font_name, size=11, bold=True)
    f_bk = Font(name=font_name, size=11, bold=True)
    f_title = Font(name=font_name, size=14, bold=True)
    f_sub = Font(name=font_name, size=11, bold=False)
    f_th = Font(name=font_name, size=11, bold=True)
    f_td = Font(name=font_name, size=11, bold=False)
    f_td_bold = Font(name=font_name, size=11, bold=True)
    f_italic = Font(name=font_name, size=11, italic=True)
    f_sig_title = Font(name=font_name, size=11, bold=True)
    f_sig_name = Font(name=font_name, size=11, bold=True)

    thin = Side(border_style="thin", color="000000")
    border_all = Border(left=thin, right=thin, top=thin, bottom=thin)
    fill_header = PatternFill(start_color="F2F4F8", end_color="F2F4F8", fill_type="solid")

    al_center = Alignment(horizontal="center", vertical="center", wrap_text=True)
    al_left = Alignment(horizontal="left", vertical="center", wrap_text=True)
    al_right = Alignment(horizontal="right", vertical="center", wrap_text=True)

    num_fmt = '#,##0'

    # Chiều rộng cột tối ưu vừa khít 1 trang A4 đứng
    col_widths = {
        "A": 5.5,
        "B": 13.0,
        "C": 13.0,
        "D": 34.0,
        "E": 6.5,
        "F": 14.5,
        "G": 12.5,
        "H": 15.0,
        "I": 12.0,
    }
    for col, w in col_widths.items():
        ws.column_dimensions[col].width = w

    company_line1 = (meta.get("companyLine1") or "CÔNG TY CỔ PHẦN THÔNG TIN").strip()
    company_line2 = (meta.get("companyLine2") or "TÍN HIỆU ĐƯỜNG SẮT SÀI GÒN").strip()
    bk_code = (meta.get("bkCode") or "BK/01").strip()
    payment_content = (meta.get("paymentContent") or "").strip()
    location = (meta.get("location") or "TP. Hồ Chí Minh").strip()

    # Hàng 1-3: Tên công ty 2 hàng canh giữa trong phạm vi A:E + BK/01 ở H1:I1
    ws.merge_cells("A1:E1")
    ws["A1"] = company_line1
    ws["A1"].font = f_company
    ws["A1"].alignment = al_center
    ws.row_dimensions[1].height = 19

    ws.merge_cells("H1:I1")
    ws["H1"] = bk_code
    ws["H1"].font = f_bk
    ws["H1"].alignment = al_center

    ws.merge_cells("A2:E2")
    ws["A2"] = company_line2
    ws["A2"].font = f_company
    ws["A2"].alignment = al_center
    ws.row_dimensions[2].height = 19

    ws.merge_cells("A3:E3")
    ws["A3"] = unit_name
    ws["A3"].font = f_unit
    ws["A3"].alignment = al_center
    ws.row_dimensions[3].height = 20

    ws.row_dimensions[4].height = 8

    # Tiêu đề bảng kê
    ws.merge_cells("A5:I5")
    ws["A5"] = "BẢNG KÊ THANH TOÁN"
    ws["A5"].font = f_title
    ws["A5"].alignment = al_center
    ws.row_dimensions[5].height = 24

    ws.merge_cells("A6:I6")
    ws["A6"] = f"Nội dung thanh toán: {payment_content}"
    ws["A6"].font = f_sub
    ws["A6"].alignment = al_center
    lines_content = max(1, math.ceil((len(payment_content) + 21) / 85))
    ws.row_dimensions[6].height = 18 * lines_content + 4

    ws.row_dimensions[7].height = 8

    # Header bảng (Row 8-9)
    ws.merge_cells("A8:A9")
    ws.merge_cells("B8:C8")
    ws.merge_cells("D8:D9")
    ws.merge_cells("E8:E9")
    ws.merge_cells("F8:H8")
    ws.merge_cells("I8:I9")

    headers_r8 = {
        "A8": "TT",
        "B8": "Chứng từ",
        "D8": "Diễn giải",
        "E8": "Mã\nCP",
        "F8": "Số tiền thanh toán kỳ này",
        "I8": "Ghi chú",
    }
    headers_r9 = {
        "B9": "Số HĐ",
        "C9": "Ngày HĐ",
        "F9": "Tiền hàng",
        "G9": "VAT",
        "H9": "Cộng",
    }
    for ref, text in {**headers_r8, **headers_r9}.items():
        ws[ref] = text

    for r in (8, 9):
        ws.row_dimensions[r].height = 21
        for c in range(1, 10):
            cell = ws.cell(row=r, column=c)
            cell.font = f_th
            cell.alignment = al_center
            cell.border = border_all
            cell.fill = fill_header

    # Dữ liệu từng dòng (số chết, STT đánh liên tục 1..N)
    data_start = 10
    curr_row = data_start
    total_sum_check = 0

    if not rows:
        ws.row_dimensions[curr_row].height = 22
        for c in range(1, 10):
            cell = ws.cell(row=curr_row, column=c)
            cell.font = f_td
            cell.border = border_all
        curr_row += 1
    else:
        for idx, item in enumerate(rows, start=1):
            sub_val = _to_int(item.get("subtotal"))
            vat_val = _to_int(item.get("vat"))
            tot_val = _to_int(item.get("total"))
            total_sum_check += tot_val

            desc_text = str(item.get("desc") or "")
            num_text = str(item.get("number") or "")
            date_text = str(item.get("date") or "")
            code_text = str(item.get("code") or "")
            note_text = str(item.get("note") or "")

            c_tt = ws.cell(row=curr_row, column=1, value=idx)
            c_num = ws.cell(row=curr_row, column=2, value=num_text)
            c_date = ws.cell(row=curr_row, column=3, value=date_text)
            c_desc = ws.cell(row=curr_row, column=4, value=desc_text)
            c_code = ws.cell(row=curr_row, column=5, value=code_text)

            # Số chết (integer) — không đặt công thức
            c_sub = ws.cell(row=curr_row, column=6, value=sub_val if sub_val != 0 else None)
            c_vat = ws.cell(row=curr_row, column=7, value=vat_val if vat_val != 0 else None)
            c_tot = ws.cell(row=curr_row, column=8, value=tot_val if tot_val != 0 else None)
            c_note = ws.cell(row=curr_row, column=9, value=note_text)

            c_num.number_format = "@"
            c_date.number_format = "@"
            for num_cell in (c_sub, c_vat, c_tot):
                num_cell.number_format = num_fmt

            c_tt.alignment = al_center
            c_num.alignment = al_center
            c_date.alignment = al_center
            c_desc.alignment = al_left
            c_code.alignment = al_center
            c_sub.alignment = al_right
            c_vat.alignment = al_right
            c_tot.alignment = al_right
            c_note.alignment = al_left

            for c in range(1, 10):
                cell = ws.cell(row=curr_row, column=c)
                cell.font = f_td
                cell.border = border_all

            # Tự động tính chiều cao dòng nếu diễn giải xuống nhiều dòng
            line_count = sum(max(1, math.ceil(len(ln) / 34)) for ln in desc_text.split("\n"))
            ws.row_dimensions[curr_row].height = max(21, line_count * 17 + 4)
            curr_row += 1

    data_end = curr_row - 1

    # Dòng Tổng cộng — CHỈ dòng tổng dùng công thức =SUM(...)
    sum_row = curr_row
    ws.merge_cells(f"A{sum_row}:E{sum_row}")
    ws[f"A{sum_row}"] = "Tổng cộng"
    ws[f"A{sum_row}"].alignment = al_center

    ws[f"F{sum_row}"] = f"=SUM(F{data_start}:F{data_end})"
    ws[f"G{sum_row}"] = f"=SUM(G{data_start}:G{data_end})"
    ws[f"H{sum_row}"] = f"=SUM(H{data_start}:H{data_end})"

    for c in range(1, 10):
        cell = ws.cell(row=sum_row, column=c)
        cell.font = f_td_bold
        cell.border = border_all
        if c in (6, 7, 8):
            cell.alignment = al_right
            cell.number_format = num_fmt
    ws.row_dimensions[sum_row].height = 23

    # Số tiền bằng chữ
    words_row = sum_row + 1
    ws.merge_cells(f"A{words_row}:I{words_row}")
    ws[f"A{words_row}"] = f"Số tiền bằng chữ : {number_to_vietnamese_words(total_sum_check)}"
    ws[f"A{words_row}"].font = f_italic
    ws[f"A{words_row}"].alignment = al_left
    ws.row_dimensions[words_row].height = 22

    # Địa danh, ngày tháng
    date_row = words_row + 1
    ws.merge_cells(f"E{date_row}:I{date_row}")
    ws[f"E{date_row}"] = f"{location}, {doc_date}"
    ws[f"E{date_row}"].font = f_italic
    ws[f"E{date_row}"].alignment = al_center
    ws.row_dimensions[date_row].height = 20

    # Hàng tiêu đề chữ ký 1
    sig_top = date_row + 1
    ws.merge_cells(f"A{sig_top}:D{sig_top}")
    ws[f"A{sig_top}"] = "CÔNG TY CP TTTH ĐS SÀI GÒN"
    ws[f"A{sig_top}"].font = f_sig_title
    ws[f"A{sig_top}"].alignment = al_center

    ws.merge_cells(f"E{sig_top}:I{sig_top}")
    ws[f"E{sig_top}"] = "ĐƠN VỊ ĐỀ NGHỊ THANH TOÁN"
    ws[f"E{sig_top}"].font = f_sig_title
    ws[f"E{sig_top}"].alignment = al_center
    ws.row_dimensions[sig_top].height = 20

    # Hàng chức danh ký
    sig_role = sig_top + 1
    role_specs = [
        (f"A{sig_role}:B{sig_role}", f"A{sig_role}", "GIÁM ĐỐC"),
        (f"C{sig_role}:D{sig_role}", f"C{sig_role}", "KẾ TOÁN TRƯỞNG"),
        (f"E{sig_role}:G{sig_role}", f"E{sig_role}", "PHỤ TRÁCH ĐƠN VỊ"),
        (f"H{sig_role}:I{sig_role}", f"H{sig_role}", "NGƯỜI LẬP BIỂU"),
    ]
    for rng, start_cell, label in role_specs:
        ws.merge_cells(rng)
        ws[start_cell] = label
        ws[start_cell].font = f_sig_title
        ws[start_cell].alignment = al_center
    ws.row_dimensions[sig_role].height = 20

    # Khoảng trống ký
    for blank_r in range(sig_role + 1, sig_role + 5):
        ws.row_dimensions[blank_r].height = 18

    # Tên người ký
    sig_name_row = sig_role + 5
    name_specs = [
        (f"A{sig_name_row}:B{sig_name_row}", f"A{sig_name_row}", meta.get("director", "")),
        (f"C{sig_name_row}:D{sig_name_row}", f"C{sig_name_row}", meta.get("chiefAcc", "")),
        (f"E{sig_name_row}:G{sig_name_row}", f"E{sig_name_row}", meta.get("unitHead", "")),
        (f"H{sig_name_row}:I{sig_name_row}", f"H{sig_name_row}", meta.get("preparer", "")),
    ]
    for rng, start_cell, label in name_specs:
        ws.merge_cells(rng)
        ws[start_cell] = label
        ws[start_cell].font = f_sig_name
        ws[start_cell].alignment = al_center
    ws.row_dimensions[sig_name_row].height = 21

    # Nếu có bảng chi tiết Giấy đi đường -> đặt ở cột K:N (bên ngoài vùng in A:I để tham khảo)
    if travelers_ref:
        ws.column_dimensions["J"].width = 3
        ws.column_dimensions["K"].width = 16
        ws.column_dimensions["L"].width = 8
        ws.column_dimensions["M"].width = 12
        ws.column_dimensions["N"].width = 13

        ws.merge_cells("K8:N8")
        ws["K8"] = "CHI TIẾT GIẤY ĐI ĐƯỜNG (THAM KHẢO)"
        ws["K8"].font = Font(name=font_name, size=10, bold=True)
        ws["K8"].alignment = al_center
        for c in range(11, 15):
            ws.cell(row=8, column=c).border = border_all
            ws.cell(row=8, column=c).fill = fill_header

        for idx, h_lbl in enumerate(["Họ tên", "Ngày", "Đơn giá", "Thành tiền"], start=11):
            cell = ws.cell(row=9, column=idx, value=h_lbl)
            cell.font = Font(name=font_name, size=10, bold=True)
            cell.alignment = al_center
            cell.border = border_all
            cell.fill = fill_header

        tr_start = 10
        tr_row = tr_start
        for t in travelers_ref:
            days = float(t.get("days") or 0)
            rate = _to_int(t.get("rate") or 0)
            amt = int(round(days * rate))
            ws.cell(row=tr_row, column=11, value=str(t.get("name") or "")).alignment = al_left
            ws.cell(row=tr_row, column=12, value=int(days) if days.is_integer() else days).alignment = al_center
            c_r = ws.cell(row=tr_row, column=13, value=rate)
            c_r.alignment = al_right
            c_r.number_format = num_fmt
            c_a = ws.cell(row=tr_row, column=14, value=amt)
            c_a.alignment = al_right
            c_a.number_format = num_fmt
            for c in range(11, 15):
                ws.cell(row=tr_row, column=c).font = Font(name=font_name, size=10)
                ws.cell(row=tr_row, column=c).border = border_all
            tr_row += 1

        ws.cell(row=tr_row, column=11, value="Tổng cộng").alignment = al_center
        c_tdays = ws.cell(row=tr_row, column=12, value=f"=SUM(L{tr_start}:L{tr_row - 1})")
        c_tdays.alignment = al_center
        ws.cell(row=tr_row, column=13, value="")
        c_tamt = ws.cell(row=tr_row, column=14, value=f"=SUM(N{tr_start}:N{tr_row - 1})")
        c_tamt.alignment = al_right
        c_tamt.number_format = num_fmt
        for c in range(11, 15):
            ws.cell(row=tr_row, column=c).font = Font(name=font_name, size=10, bold=True)
            ws.cell(row=tr_row, column=c).border = border_all

    # Cấu hình in ấn chuẩn A4 (chỉ in vùng bảng kê A1:I...)
    ws.print_area = f"A1:I{sig_name_row}"
    ws.page_setup.paperSize = ws.PAPERSIZE_A4
    ws.page_setup.orientation = ws.ORIENTATION_PORTRAIT
    ws.sheet_properties.pageSetUpPr.fitToPage = True
    ws.page_setup.fitToWidth = 1
    ws.page_setup.fitToHeight = 0
    ws.page_margins.left = 0.4
    ws.page_margins.right = 0.35
    ws.page_margins.top = 0.5
    ws.page_margins.bottom = 0.5
    ws.views.sheetView[0].showGridLines = True


def generate_excel_bytes(payload: Dict[str, Any]) -> bytes:
    meta = payload.get("meta") or {}
    invoices = payload.get("invoices") or []
    travelers = payload.get("travelers") or []
    include_gdd = payload.get("includeGdd", True)

    food_rows = [
        {
            "number": x.get("number", ""),
            "date": x.get("date", ""),
            "desc": x.get("desc", ""),
            "code": x.get("code", ""),
            "subtotal": _to_int(x.get("subtotal")),
            "vat": _to_int(x.get("vat")),
            "total": _to_int(x.get("total")),
            "note": x.get("note", ""),
        }
        for x in invoices
        if x.get("category") == "food"
    ]

    travel_rows = []
    gdd = compute_gdd(travelers, include_gdd)
    if gdd["include"] and gdd["total"] > 0:
        travel_rows.append(
            {
                "number": "",
                "date": "",
                "desc": gdd["desc"],
                "code": "",
                "subtotal": gdd["total"],
                "vat": 0,
                "total": gdd["total"],
                "note": "",
            }
        )

    for cat in ("ticket", "hotel"):
        for x in invoices:
            if x.get("category") == cat:
                travel_rows.append(
                    {
                        "number": x.get("number", ""),
                        "date": x.get("date", ""),
                        "desc": x.get("desc", ""),
                        "code": x.get("code", ""),
                        "subtotal": _to_int(x.get("subtotal")),
                        "vat": _to_int(x.get("vat")),
                        "total": _to_int(x.get("total")),
                        "note": x.get("note", ""),
                    }
                )

    wb = openpyxl.Workbook()

    ws_food = wb.active
    ws_food.title = "BK_An_Uong"
    _build_bk_sheet(
        ws_food,
        meta=meta,
        unit_name=meta.get("unitFood") or "Phòng Tổ chức hành chính",
        doc_date=meta.get("dateFood") or "",
        rows=food_rows,
        travelers_ref=None,
    )

    ws_travel = wb.create_sheet(title="BK_Cong_Tac_Phi")
    _build_bk_sheet(
        ws_travel,
        meta=meta,
        unit_name=meta.get("unitTravel") or "Phòng Kỹ thuật An toàn",
        doc_date=meta.get("dateTravel") or "",
        rows=travel_rows,
        travelers_ref=travelers if gdd["include"] else None,
    )

    buf = io.BytesIO()
    wb.save(buf)
    return buf.getvalue()


# =====================================================================
# 2. WORD EXPORTER (CHUẨN NGHỊ ĐỊNH 30/2020/NĐ-CP — CHỈ NHÓM ĂN UỐNG)
# =====================================================================
def _set_table_borders_none(table):
    tblPr = table._tbl.tblPr
    borders = parse_xml(
        f'<w:tblBorders {nsdecls("w")}>'
        '<w:top w:val="none" w:sz="0" w:space="0" w:color="auto"/>'
        '<w:left w:val="none" w:sz="0" w:space="0" w:color="auto"/>'
        '<w:bottom w:val="none" w:sz="0" w:space="0" w:color="auto"/>'
        '<w:right w:val="none" w:sz="0" w:space="0" w:color="auto"/>'
        '<w:insideH w:val="none" w:sz="0" w:space="0" w:color="auto"/>'
        '<w:insideV w:val="none" w:sz="0" w:space="0" w:color="auto"/>'
        '</w:tblBorders>'
    )
    tblPr.append(borders)


def _set_cell_margins(cell, top=0, bottom=0, left=0, right=0):
    tcPr = cell._tc.get_or_add_tcPr()
    tcMar = OxmlElement("w:tcMar")
    for name, val in (("top", top), ("bottom", bottom), ("left", left), ("right", right)):
        node = OxmlElement(f"w:{name}")
        node.set(qn("w:w"), str(val))
        node.set(qn("w:type"), "dxa")
        tcMar.append(node)
    tcPr.append(tcMar)


def _add_centered_rule(container_cell, width_mm: float, thickness_eighth_pt: int = 8):
    """Thêm đường kẻ ngang chuẩn Nghị định 30 (canh giữa dưới tên đơn vị / tiêu ngữ)."""
    sub_tbl = container_cell.add_table(rows=1, cols=1)
    sub_tbl.alignment = WD_TABLE_ALIGNMENT.CENTER
    sub_tbl.autofit = False
    sub_cell = sub_tbl.cell(0, 0)
    sub_cell.width = Mm(width_mm)
    _set_cell_margins(sub_cell, top=0, bottom=0, left=0, right=0)

    # Chỉ đặt đường viền dưới (bottom border)
    tcPr = sub_cell._tc.get_or_add_tcPr()
    borders = parse_xml(
        f'<w:tcBorders {nsdecls("w")}>'
        '<w:top w:val="none"/>'
        '<w:left w:val="none"/>'
        f'<w:bottom w:val="single" w:sz="{thickness_eighth_pt}" w:space="0" w:color="000000"/>'
        '<w:right w:val="none"/>'
        '</w:tcBorders>'
    )
    tcPr.append(borders)

    p = sub_cell.paragraphs[0]
    p.paragraph_format.space_before = Pt(0)
    p.paragraph_format.space_after = Pt(0)
    p.paragraph_format.line_spacing = 0.25
    run = p.add_run("")
    run.font.size = Pt(2)


def _add_run(p, text: str, size_pt: float = 14, bold: bool = False, italic: bool = False):
    r = p.add_run(text)
    r.font.name = "Times New Roman"
    r.font.size = Pt(size_pt)
    r.font.color.rgb = RGBColor(0, 0, 0)
    r.bold = bold
    r.italic = italic
    # Đảm bảo rFonts đồng nhất trên Windows Word
    rPr = r._r.get_or_add_rPr()
    rFonts = rPr.find(qn("w:rFonts"))
    if rFonts is None:
        rFonts = OxmlElement("w:rFonts")
        rPr.insert(0, rFonts)
    for attr in ("ascii", "hAnsi", "cs", "eastAsia"):
        rFonts.set(qn(f"w:{attr}"), "Times New Roman")
    return r


def generate_word_bytes(payload: Dict[str, Any]) -> bytes:
    """Xuất file Word Giấy đề nghị thanh toán (chuẩn Nghị định 30/2020/NĐ-CP) chỉ cho nhóm Ăn uống."""
    meta = payload.get("meta") or {}
    invoices = payload.get("invoices") or []
    food_invs = [x for x in invoices if x.get("category") == "food"]
    total_food = sum(_to_int(x.get("total")) for x in food_invs)

    doc = Document()

    # Thiết lập khổ A4 và lề chuẩn Nghị định 30/2020/NĐ-CP
    section = doc.sections[0]
    section.page_width = Mm(210)
    section.page_height = Mm(297)
    section.top_margin = Mm(20)
    section.bottom_margin = Mm(20)
    section.left_margin = Mm(30)
    section.right_margin = Mm(15)

    # Style mặc định
    normal_style = doc.styles["Normal"]
    normal_style.font.name = "Times New Roman"
    normal_style.font.size = Pt(14)

    # ----- 1. QUỐC HIỆU / TIÊU NGỮ & TÊN CƠ QUAN BAN HÀNH (BẢNG 2 CỘT KHÔNG VIỀN) -----
    hdr_tbl = doc.add_table(rows=1, cols=2)
    hdr_tbl.alignment = WD_TABLE_ALIGNMENT.CENTER
    hdr_tbl.autofit = False
    _set_table_borders_none(hdr_tbl)

    left_cell = hdr_tbl.cell(0, 0)
    right_cell = hdr_tbl.cell(0, 1)
    left_cell.width = Mm(73)
    right_cell.width = Mm(92)
    left_cell.vertical_alignment = WD_ALIGN_VERTICAL.TOP
    right_cell.vertical_alignment = WD_ALIGN_VERTICAL.TOP
    _set_cell_margins(left_cell, top=0, bottom=0, left=0, right=40)
    _set_cell_margins(right_cell, top=0, bottom=0, left=40, right=0)

    company_line1 = (meta.get("companyLine1") or "CÔNG TY CỔ PHẦN THÔNG TIN").strip().upper()
    company_line2 = (meta.get("companyLine2") or "TÍN HIỆU ĐƯỜNG SẮT SÀI GÒN").strip().upper()
    unit_food = (meta.get("unitFood") or "PHÒNG TỔ CHỨC HÀNH CHÍNH").strip().upper()

    # Cột trái: 2 dòng tên công ty canh giữa + tên phòng in đậm + gạch chân chuẩn NĐ 30
    p_c1 = left_cell.paragraphs[0]
    p_c1.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_c1.paragraph_format.space_before = Pt(0)
    p_c1.paragraph_format.space_after = Pt(0)
    p_c1.paragraph_format.line_spacing = 1.08
    _add_run(p_c1, company_line1, size_pt=12, bold=False)

    p_c2 = left_cell.add_paragraph()
    p_c2.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_c2.paragraph_format.space_before = Pt(0)
    p_c2.paragraph_format.space_after = Pt(1)
    p_c2.paragraph_format.line_spacing = 1.08
    _add_run(p_c2, company_line2, size_pt=12, bold=False)

    p_u = left_cell.add_paragraph()
    p_u.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_u.paragraph_format.space_before = Pt(0)
    p_u.paragraph_format.space_after = Pt(2)
    p_u.paragraph_format.line_spacing = 1.08
    _add_run(p_u, unit_food, size_pt=12, bold=True)

    _add_centered_rule(left_cell, width_mm=28, thickness_eighth_pt=6)

    # Cột phải: Quốc hiệu & Tiêu ngữ + gạch chân dài bằng dòng chữ
    p_qh = right_cell.paragraphs[0]
    p_qh.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_qh.paragraph_format.space_before = Pt(0)
    p_qh.paragraph_format.space_after = Pt(2)
    p_qh.paragraph_format.line_spacing = 1.08
    _add_run(p_qh, "CỘNG HÒA XÃ HỘI CHỦ NGHĨA VIỆT NAM", size_pt=12, bold=True)

    p_tn = right_cell.add_paragraph()
    p_tn.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_tn.paragraph_format.space_before = Pt(0)
    p_tn.paragraph_format.space_after = Pt(2)
    p_tn.paragraph_format.line_spacing = 1.08
    _add_run(p_tn, "Độc lập – Tự do – Hạnh phúc", size_pt=13, bold=True)

    _add_centered_rule(right_cell, width_mm=56, thickness_eighth_pt=8)

    # ----- 2. TIÊU ĐỀ VĂN BẢN -----
    p_title = doc.add_paragraph()
    p_title.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_title.paragraph_format.space_before = Pt(16)
    p_title.paragraph_format.space_after = Pt(8)
    _add_run(p_title, (meta.get("wordTitle") or "GIẤY ĐỀ NGHỊ THANH TOÁN").strip().upper(), size_pt=14, bold=True)

    p_to = doc.add_paragraph()
    p_to.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_to.paragraph_format.space_before = Pt(0)
    p_to.paragraph_format.space_after = Pt(14)
    _add_run(p_to, (meta.get("wordRecipient") or "Kính gửi: Giám đốc Công ty Cổ phần TTTH ĐS Sài Gòn").strip(), size_pt=14)

    # ----- 3. NỘI DUNG -----
    indent_cm = Mm(12.7)

    p_name = doc.add_paragraph()
    p_name.paragraph_format.first_line_indent = indent_cm
    p_name.paragraph_format.space_before = Pt(0)
    p_name.paragraph_format.space_after = Pt(6)
    p_name.paragraph_format.line_spacing = 1.15
    _add_run(p_name, f"Tôi tên: {meta.get('preparer', '')}", size_pt=14)

    p_role = doc.add_paragraph()
    p_role.paragraph_format.first_line_indent = indent_cm
    p_role.paragraph_format.space_before = Pt(0)
    p_role.paragraph_format.space_after = Pt(6)
    p_role.paragraph_format.line_spacing = 1.15
    _add_run(p_role, f"Chức vụ: {meta.get('preparerRole', '')}", size_pt=14)

    word_basis = (meta.get("wordBasis") or "").strip()
    work_detail = (meta.get("workDetail") or "").strip()
    from_date = (meta.get("fromDate") or "").strip()
    to_date = (meta.get("toDate") or "").strip()
    work_detail_filled = work_detail.replace("{FROM}", from_date).replace("{TO}", to_date)

    body_text = " ".join(x for x in (word_basis, work_detail_filled) if x)
    p_body = doc.add_paragraph()
    p_body.alignment = WD_ALIGN_PARAGRAPH.JUSTIFY
    p_body.paragraph_format.first_line_indent = indent_cm
    p_body.paragraph_format.space_before = Pt(0)
    p_body.paragraph_format.space_after = Pt(6)
    p_body.paragraph_format.line_spacing = 1.2
    _add_run(p_body, body_text, size_pt=14)

    p_lead = doc.add_paragraph()
    p_lead.paragraph_format.first_line_indent = indent_cm
    p_lead.paragraph_format.space_before = Pt(0)
    p_lead.paragraph_format.space_after = Pt(6)
    p_lead.paragraph_format.line_spacing = 1.15
    _add_run(p_lead, "Đoàn có chi phí như sau:", size_pt=14)

    # Danh sách hóa đơn ăn uống (bảng không viền thẳng cột như mẫu)
    if food_invs:
        inv_tbl = doc.add_table(rows=len(food_invs) + 1, cols=3)
        inv_tbl.alignment = WD_TABLE_ALIGNMENT.LEFT
        inv_tbl.autofit = False
        _set_table_borders_none(inv_tbl)

        col_w = [Mm(56), Mm(54), Mm(55)]
        for r_idx, inv in enumerate(food_invs):
            row_cells = inv_tbl.rows[r_idx].cells
            vals = [
                f"Hóa đơn số: {inv.get('number', '')}",
                f"Ngày: {inv.get('date', '')}",
                f"Số tiền: {_fmt_dot(inv.get('total'))}",
            ]
            for c_idx, txt in enumerate(vals):
                cell = row_cells[c_idx]
                cell.width = col_w[c_idx]
                _set_cell_margins(cell, top=35, bottom=35, left=720 if c_idx == 0 else 60, right=40)
                p = cell.paragraphs[0]
                p.paragraph_format.space_before = Pt(0)
                p.paragraph_format.space_after = Pt(0)
                p.paragraph_format.line_spacing = 1.15
                _add_run(p, txt, size_pt=14)

        # Dòng Tổng cộng nằm thẳng hàng
        sum_cells = inv_tbl.rows[len(food_invs)].cells
        sum_cells[0].width = col_w[0]
        sum_cells[1].width = col_w[1]
        sum_cells[2].width = col_w[2]
        _set_cell_margins(sum_cells[0], top=60, bottom=40, left=720, right=40)
        _set_cell_margins(sum_cells[1], top=60, bottom=40, left=60, right=40)
        _set_cell_margins(sum_cells[2], top=60, bottom=40, left=60, right=40)

        p_s0 = sum_cells[0].paragraphs[0]
        p_s0.paragraph_format.space_before = Pt(0)
        p_s0.paragraph_format.space_after = Pt(0)
        _add_run(p_s0, "Tổng cộng:", size_pt=14, bold=True)

        p_s1 = sum_cells[1].paragraphs[0]
        p_s1.paragraph_format.space_before = Pt(0)
        p_s1.paragraph_format.space_after = Pt(0)
        _add_run(p_s1, f"{_fmt_dot(total_food)} đ", size_pt=14, bold=True)
    else:
        p_empty = doc.add_paragraph()
        p_empty.paragraph_format.first_line_indent = indent_cm
        _add_run(p_empty, "(Chưa có hóa đơn ăn uống nào)", size_pt=14, italic=True)

    # Bằng chữ
    p_words = doc.add_paragraph()
    p_words.paragraph_format.space_before = Pt(6)
    p_words.paragraph_format.space_after = Pt(6)
    p_words.paragraph_format.line_spacing = 1.15
    _add_run(p_words, f"(Bằng chữ: {number_to_vietnamese_words(total_food)})", size_pt=14, italic=True)

    # Câu đề nghị & cảm ơn
    p_req = doc.add_paragraph()
    p_req.alignment = WD_ALIGN_PARAGRAPH.JUSTIFY
    p_req.paragraph_format.first_line_indent = indent_cm
    p_req.paragraph_format.space_before = Pt(0)
    p_req.paragraph_format.space_after = Pt(6)
    p_req.paragraph_format.line_spacing = 1.15
    _add_run(
        p_req,
        "Kính đề nghị Giám đốc Công ty chấp thuận cho thanh toán chi phí trên (có hóa đơn tài chính kèm theo)",
        size_pt=14,
    )

    p_thx = doc.add_paragraph()
    p_thx.paragraph_format.first_line_indent = indent_cm
    p_thx.paragraph_format.space_before = Pt(0)
    p_thx.paragraph_format.space_after = Pt(14)
    p_thx.paragraph_format.line_spacing = 1.15
    _add_run(p_thx, "Xin trân trọng cảm ơn !", size_pt=14)

    # ----- 4. PHẦN KÝ DUYỆT (BẢNG 2 CỘT KHÔNG VIỀN) -----
    sig_tbl = doc.add_table(rows=1, cols=2)
    sig_tbl.alignment = WD_TABLE_ALIGNMENT.CENTER
    sig_tbl.autofit = False
    _set_table_borders_none(sig_tbl)

    s_left = sig_tbl.cell(0, 0)
    s_right = sig_tbl.cell(0, 1)
    s_left.width = Mm(78)
    s_right.width = Mm(87)
    _set_cell_margins(s_left, top=0, bottom=0, left=0, right=40)
    _set_cell_margins(s_right, top=0, bottom=0, left=40, right=0)

    location = (meta.get("location") or "Tp. Hồ Chí Minh").strip()
    date_word = (meta.get("dateWord") or "").strip()

    # Cột trái: Giám đốc (Duyệt)
    p_l0 = s_left.paragraphs[0]
    p_l0.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_l0.paragraph_format.space_after = Pt(4)
    _add_run(p_l0, " ", size_pt=13)

    p_l1 = s_left.add_paragraph()
    p_l1.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_l1.paragraph_format.space_before = Pt(0)
    p_l1.paragraph_format.space_after = Pt(2)
    _add_run(p_l1, "GIÁM ĐỐC", size_pt=14, bold=True)

    p_l2 = s_left.add_paragraph()
    p_l2.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_l2.paragraph_format.space_before = Pt(0)
    p_l2.paragraph_format.space_after = Pt(54)
    _add_run(p_l2, "(Duyệt)", size_pt=13)

    p_l3 = s_left.add_paragraph()
    p_l3.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_l3.paragraph_format.space_before = Pt(0)
    p_l3.paragraph_format.space_after = Pt(0)
    _add_run(p_l3, meta.get("director", ""), size_pt=14, bold=True)

    # Cột phải: Ngày tháng + Người đề nghị
    p_r0 = s_right.paragraphs[0]
    p_r0.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_r0.paragraph_format.space_before = Pt(0)
    p_r0.paragraph_format.space_after = Pt(4)
    _add_run(p_r0, f"{location}, {date_word}", size_pt=13, italic=True)

    p_r1 = s_right.add_paragraph()
    p_r1.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_r1.paragraph_format.space_before = Pt(0)
    p_r1.paragraph_format.space_after = Pt(70)
    _add_run(p_r1, "Người đề nghị", size_pt=14, bold=True)

    p_r2 = s_right.add_paragraph()
    p_r2.alignment = WD_ALIGN_PARAGRAPH.CENTER
    p_r2.paragraph_format.space_before = Pt(0)
    p_r2.paragraph_format.space_after = Pt(0)
    _add_run(p_r2, meta.get("preparer", ""), size_pt=14, bold=True)

    buf = io.BytesIO()
    doc.save(buf)
    return buf.getvalue()