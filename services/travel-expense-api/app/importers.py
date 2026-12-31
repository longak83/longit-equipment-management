# -*- coding: utf-8 -*-
"""Import hóa đơn từ PDF (hóa đơn điện tử/vé tàu/khách sạn), XML (TT78), ZIP, Excel (.xlsx) và CSV."""

import csv
import io
import re
import unicodedata
import xml.etree.ElementTree as ET
import zipfile
from datetime import datetime, date
from typing import List, Dict, Any, Tuple

import openpyxl

try:
    import pymupdf as fitz
except ImportError:
    try:
        import fitz  # PyMuPDF fallback
    except ImportError:
        fitz = None


def _strip_accents(text: str) -> str:
    if not text:
        return ""
    s = unicodedata.normalize("NFD", str(text))
    s = "".join(ch for ch in s if unicodedata.category(ch) != "Mn")
    return s.replace("đ", "d").replace("Đ", "D").lower()


def _parse_int(val) -> int:
    if val is None:
        return 0
    if isinstance(val, (int, float)):
        return int(round(val))
    s = str(val).strip()
    if not s:
        return 0
    # Xử lý trường hợp số thập phân dạng 1260000.00 hoặc 1,260,000 hoặc 1.260.000
    if re.fullmatch(r"-?\d+\.\d{1,4}", s):
        try:
            return int(round(float(s)))
        except ValueError:
            pass
    cleaned = re.sub(r"[^\d\-]", "", s)
    try:
        return int(cleaned) if cleaned and cleaned != "-" else 0
    except ValueError:
        return 0


def _format_date(val) -> str:
    if val is None:
        return ""
    if isinstance(val, (datetime, date)):
        return val.strftime("%d/%m/%Y")
    s = str(val).strip()
    if not s:
        return ""
    # YYYY-MM-DD hoặc YYYY-MM-DDTHH:MM:SS
    m = re.match(r"^(\d{4})-(\d{1,2})-(\d{1,2})", s)
    if m:
        return f"{int(m.group(3)):02d}/{int(m.group(2)):02d}/{m.group(1)}"
    # DD/MM/YYYY hoặc D/M/YYYY
    m = re.match(r"^(\d{1,2})[/\-](\d{1,2})[/\-](\d{4})", s)
    if m:
        d, mo, y = int(m.group(1)), int(m.group(2)), m.group(3)
        # Nếu định dạng M/D/YYYY từ Excel (số thứ 2 > 12) thì đảo lại
        if mo > 12 and d <= 12:
            d, mo = mo, d
        return f"{d:02d}/{mo:02d}/{y}"
    return s


def guess_category(text: str, filename: str = "") -> Tuple[str, str]:
    """Đoán loại hóa đơn (food / ticket / hotel) và diễn giải gợi ý dựa trên nội dung & tên file."""
    fn_norm = " " + _strip_accents(filename).replace("_", " ").replace("-", " ") + " "
    norm = " " + _strip_accents(text) + " "

    # Ưu tiên dấu hiệu rõ ràng ngay trong tên file người dùng đặt (VD: "HD an sang...", "HD KS...", "HD grab...", "HD ve tau...")
    if any(k in fn_norm for k in [" an sang ", " an trua ", " an toi ", " an uong ", " nha hang ", " com ", " pho ", " tiep khach "]):
        return "food", "hóa đơn ăn uống"
    if any(k in fn_norm for k in [" ks ", " khach san ", " hotel ", " phong nghi ", " nha nghi "]):
        return "hotel", "Phòng nghỉ"
    if any(k in fn_norm for k in [" ve tau ", " tau hoa "]):
        return "ticket", "Vé tàu"
    if any(k in fn_norm for k in [" grab ", " taxi ", " xanh sm "]):
        return "ticket", "Cước taxi/xe"
    if any(k in fn_norm for k in [" ve xe ", " xe khach ", " may bay "]):
        return "ticket", "Vé xe"

    ticket_kw = [
        "ve tau", "duong sat", "van tai hanh khach", "van tai duong sat",
        "ve xe", "xe khach", "nha xe", "phuong trang", "thanh buoi",
        "ve may bay", "hang khong", "vietnam airlines", "vietjet", "bamboo",
        "tau hoa", "cuoc van chuyen hanh khach", "taxi", "grab", "xanh sm", "be group"
    ]
    hotel_kw = [
        "khach san", "hotel", "phong nghi", "nha nghi", "luu tru",
        "resort", "homestay", "tien phong", "dich vu nghi", "motel"
    ]
    food_kw = [
        "an uong", "nha hang", "quan an", "am thuc", "com ", "com nieu",
        "hai san", "lau ", "nuong", "tiep khach", "dich vu an", "thuc an",
        "do an", "nuoc uong", "ca phe", "coffee", "bia ", "ruou", "mon an",
        "bufet", "buffet", "bep ", "pho ", "bun ", "hu tieu"
    ]

    for kw in ticket_kw:
        if kw in norm:
            if any(x in norm for x in ["taxi", "grab", "xanh sm"]):
                return "ticket", "Cước taxi/xe"
            if "xe" in norm and "tau" not in norm:
                return "ticket", "Vé xe"
            return "ticket", "Vé tàu"

    for kw in hotel_kw:
        if kw in norm:
            return "hotel", "Phòng nghỉ"

    for kw in food_kw:
        if kw in norm:
            return "food", "hóa đơn ăn uống"

    # Mặc định nếu không rõ -> ăn uống (người dùng đổi lại dễ dàng trên bảng preview)
    return "food", "hóa đơn ăn uống"


def _local_tag(tag: str) -> str:
    if "}" in tag:
        return tag.split("}", 1)[1]
    return tag


def _find_text_by_path(root: ET.Element, path_parts: List[str]) -> str:
    """Tìm text theo danh sách tên tag (bỏ qua XML namespace)."""
    def walk(node, idx):
        if idx == len(path_parts):
            return (node.text or "").strip()
        target = path_parts[idx]
        for child in node:
            if _local_tag(child.tag) == target:
                res = walk(child, idx + 1)
                if res:
                    return res
        return ""

    # Tìm từ root hoặc bất kỳ nhánh DLHDon nào
    for elem in root.iter():
        if _local_tag(elem.tag) == path_parts[0]:
            res = walk(elem, 1)
            if res:
                return res
    return ""


def _find_first_text(root: ET.Element, tag_names: List[str]) -> str:
    targets = set(tag_names)
    for elem in root.iter():
        if _local_tag(elem.tag) in targets:
            txt = (elem.text or "").strip()
            if txt:
                return txt
    return ""


def parse_einvoice_xml(raw_bytes: bytes, filename: str = "") -> Dict[str, Any]:
    """Đọc 1 file XML hóa đơn điện tử Việt Nam (chuẩn TT78/2021/TT-BTC hoặc TT32)."""
    try:
        root = ET.fromstring(raw_bytes)
    except ET.ParseError:
        # Thử decode UTF-8 BOM / lỗi ký tự đầu
        text = raw_bytes.decode("utf-8-sig", errors="ignore").strip()
        start = text.find("<")
        if start > 0:
            text = text[start:]
        root = ET.fromstring(text.encode("utf-8"))

    inv_number = _find_first_text(root, ["SHDon", "invNumber", "InvoiceNumber", "SoHoaDon"])
    inv_date = _format_date(_find_first_text(root, ["NLap", "invDate", "InvoiceDate", "NgayLap"]))
    seller_name = _find_text_by_path(root, ["NBan", "Ten"]) or _find_first_text(root, ["SellerLegalName", "TenNBan"])

    # Gom tên hàng hóa / dịch vụ
    item_names = []
    for elem in root.iter():
        if _local_tag(elem.tag) in ("THHDVu", "ItemName", "TenHangHoa"):
            t = (elem.text or "").strip()
            if t and t not in item_names:
                item_names.append(t)

    subtotal_raw = _find_first_text(root, ["TgTCThue", "TotalAmountWithoutVAT"])
    vat_raw = _find_first_text(root, ["TgTThue", "TotalVATAmount"])
    total_raw = _find_first_text(root, ["TgTTTBSo", "TotalAmountWithVAT"])

    subtotal = _parse_int(subtotal_raw)
    vat = _parse_int(vat_raw)
    total = _parse_int(total_raw)

    # Fallback khi hóa đơn không tách TgTCThue (ví dụ hóa đơn bán hàng trực tiếp)
    if total == 0 and (subtotal > 0 or vat > 0):
        total = subtotal + vat
    if subtotal == 0 and total > 0:
        subtotal = max(0, total - vat)

    combined_text = f"{seller_name} {' '.join(item_names[:5])}"
    category, suggested_desc = guess_category(combined_text)

    note_parts = []
    if seller_name:
        note_parts.append(seller_name)
    if item_names:
        sample_items = ", ".join(item_names[:2])
        if len(sample_items) > 80:
            sample_items = sample_items[:77] + "..."
        note_parts.append(sample_items)

    return {
        "category": category,
        "number": inv_number,
        "date": inv_date,
        "desc": suggested_desc,
        "code": "",
        "subtotal": subtotal,
        "vat": vat,
        "total": total,
        "note": "",
        "source_info": " | ".join(note_parts) or filename,
    }


def _parse_vn_money_token(token: str) -> int:
    """Chuyển đổi 1 chuỗi tiền tệ Việt Nam (vd: 1.260.000 | 1,260,000 | 1.260.000,00 | 1,260,000.00) sang số nguyên."""
    if not token:
        return 0
    s = str(token).strip()
    if not s:
        return 0
    # Trường hợp 1.260.000,00 hoặc 1.260.000,50 (chấm nghìn, phẩy thập phân)
    if re.fullmatch(r"\d{1,3}(?:\.\d{3})+,\d{1,4}", s):
        s = s.split(",", 1)[0].replace(".", "")
        return int(s)
    # Trường hợp 1,260,000.00 (phẩy nghìn, chấm thập phân)
    if re.fullmatch(r"\d{1,3}(?:,\d{3})+\.\d{1,4}", s):
        s = s.split(".", 1)[0].replace(",", "")
        return int(s)
    # Trường hợp 1260000.00 hoặc 1260000,00 (không dấu nghìn, có phần thập phân 1-2 chữ số)
    if re.fullmatch(r"\d+[\.,]\d{1,2}", s):
        left, right = re.split(r"[\.,]", s, maxsplit=1)
        if len(right) <= 2:
            return int(left)
    # Trường hợp 1.260.000 hoặc 1,260,000
    if re.fullmatch(r"\d{1,3}(?:[\.,\s]\d{3})+", s):
        return int(re.sub(r"[^\d]", "", s))
    # Chuỗi số nguyên thuần
    if re.fullmatch(r"\d+", s):
        return int(s)
    return _parse_int(s)


def _extract_money_candidates(text: str) -> List[int]:
    """Tìm các giá trị tiền tệ hợp lệ trong 1 đoạn văn bản (bỏ qua % thuế suất, ngày tháng, MST)."""
    if not text:
        return []
    # Bỏ các đoạn ngày tháng (dd/mm/yyyy), tỷ lệ phần trăm (8%, 10%)
    cleaned = re.sub(r"\b\d{1,2}[/\-]\d{1,2}[/\-]\d{2,4}\b", " ", text)
    cleaned = re.sub(r"\b\d+(?:[\.,]\d+)?\s*%", " ", cleaned)
    pattern = r"(?<!\d)(\d{1,3}(?:[\.,]\d{3})+(?:[\.,]\d{1,2})?|\d{4,12}(?:[\.,]\d{1,2})?)(?!\d)"
    vals = []
    for m in re.finditer(pattern, cleaned):
        tok = m.group(1)
        v = _parse_vn_money_token(tok)
        # Lọc bỏ giá trị quá lớn bất thường (ví dụ mã số thuế 10-13 chữ số không có dấu chấm/phẩy)
        if re.fullmatch(r"\d{10,}", tok):
            continue
        if v >= 0:
            vals.append(v)
    return vals


def _extract_amount_by_labels(lines: List[str], label_patterns: List[str], exclude_patterns: List[str] = None) -> int:
    """Tìm số tiền tương ứng với danh sách nhãn chuẩn trên hóa đơn PDF Việt Nam."""
    exclude_patterns = exclude_patterns or []
    found_val = None

    for idx, raw_line in enumerate(lines):
        norm = _strip_accents(raw_line)
        if any(re.search(ep, norm) for ep in exclude_patterns):
            continue
        for pat in label_patterns:
            m = re.search(pat, norm)
            if not m:
                continue
            # Ưu tiên lấy số nằm SAU vị trí nhãn trên cùng 1 dòng
            after_label = raw_line[m.end():]
            cands = _extract_money_candidates(after_label)
            if cands:
                found_val = cands[-1]
                break
            # Nếu nhãn nằm cuối dòng, kiểm tra dòng ngay sau (trường hợp PDF 2 cột)
            if idx + 1 < len(lines):
                next_norm = _strip_accents(lines[idx + 1])
                if not any(re.search(ep, next_norm) for ep in exclude_patterns):
                    next_cands = _extract_money_candidates(lines[idx + 1])
                    if next_cands and len(lines[idx + 1].strip()) <= 35:
                        found_val = next_cands[-1]
                        break
            # Fallback: lấy số trên cả dòng
            all_cands = _extract_money_candidates(raw_line)
            if all_cands:
                found_val = all_cands[-1]
                break
    return found_val if found_val is not None else 0


def _parse_pdf_text_single_invoice(text_sorted: str, text_raw: str, filename: str) -> Dict[str, Any]:
    """Phân tích nội dung text của 1 hóa đơn PDF Việt Nam."""
    lines_sorted = [ln.strip() for ln in text_sorted.splitlines() if ln.strip()]
    lines_raw = [ln.strip() for ln in text_raw.splitlines() if ln.strip()]
    # Kết hợp tìm kiếm ưu tiên bản sort=True (giữ đúng hàng ngang), fallback raw
    full_sorted = "\n".join(lines_sorted)
    full_raw = "\n".join(lines_raw)
    norm_full = _strip_accents(full_sorted)

    # 1. SỐ HÓA ĐƠN
    inv_number = ""
    num_patterns = [
        r"(?:so\s*hoa\s*don|so\s*hd|so\s*\(?\s*no\.?\s*\)?|so\s*/\s*no\.?|invoice\s*no\.?)\s*[:.#\-]?\s*([0-9]{1,10})\b",
        r"(?:so\s*ve|ticket\s*no\.?)\s*[:.#\-]?\s*([0-9A-Za-z]{4,14})\b",
    ]
    for source_text in (full_sorted, full_raw):
        src_norm = _strip_accents(source_text)
        for pat in num_patterns:
            m = re.search(pat, src_norm)
            if m:
                inv_number = m.group(1).strip()
                break
        if inv_number:
            break

    # Fallback tìm dòng có chữ "Số:" ở phần đầu hóa đơn (tránh MST, SĐT, STK, Số tiền, Số lượng)
    if not inv_number:
        bad_prefix = ("ma so", "dien thoai", "tai khoan", "so tien", "so luong", "so ghe", "so toa", "so cho", "so hieu", "so bang")
        for ln in lines_sorted[:25] + lines_raw[:25]:
            nl = _strip_accents(ln)
            if any(bp in nl for bp in bad_prefix):
                continue
            m = re.search(r"(?:^|\s)so\s*[:.]\s*([0-9]{1,10})\b", nl)
            if m:
                inv_number = m.group(1)
                break

    # 2. NGÀY HÓA ĐƠN
    inv_date = ""
    # Mẫu: Ngày (Day) 25 tháng (Month) 03 năm (Year) 2026
    vn_date_pat = r"ngay(?:\s*\([^)]*\))?\s*(\d{1,2})\s*thang(?:\s*\([^)]*\))?\s*(\d{1,2})\s*nam(?:\s*\([^)]*\))?\s*(\d{4})"
    for source_text in (full_sorted, full_raw):
        m = re.search(vn_date_pat, _strip_accents(source_text))
        if m:
            inv_date = f"{int(m.group(1)):02d}/{int(m.group(2)):02d}/{m.group(3)}"
            break

    if not inv_date:
        # Mẫu: Ngày lập / Ngày HĐ / Date: 25/03/2026
        for source_text in (full_sorted, full_raw):
            m = re.search(
                r"(?:ngay\s*lap|ngay\s*hd|ngay\s*hoa\s*don|ngay\s*xuat|date)\s*[:.]?\s*(\d{1,2}[/\-]\d{1,2}[/\-]\d{4})",
                _strip_accents(source_text),
            )
            if m:
                inv_date = _format_date(m.group(1))
                break

    if not inv_date:
        # Fallback: ngày đầu tiên dd/mm/yyyy xuất hiện trong văn bản
        m = re.search(r"\b(\d{1,2}/\d{1,2}/20\d{2})\b", full_sorted)
        if m:
            inv_date = _format_date(m.group(1))

    # 3. SỐ TIỀN: TIỀN HÀNG, VAT, TỔNG CỘNG THANH TOÁN (SỐ CHẾT)
    total_labels = [
        r"tong\s*cong\s*tien\s*thanh\s*toan",
        r"tong\s*tien\s*thanh\s*toan",
        r"tong\s*thanh\s*toan",
        r"tong\s*cong\s*thanh\s*toan",
        r"so\s*tien\s*thanh\s*toan",
        r"total\s*payment",
        r"tong\s*cong\s*(?:\([^)]*\))?\s*:",
    ]
    subtotal_labels = [
        r"cong\s*tien\s*hang(?:\s*hoa)?",
        r"tong\s*tien\s*hang",
        r"cong\s*tien\s*dich\s*vu",
        r"tong\s*tien\s*chua\s*(?:co\s*)?thue",
        r"cong\s*tien\s*chua\s*(?:co\s*)?thue",
        r"thanh\s*tien\s*chua\s*thue",
        r"tien\s*hang\s*(?:\([^)]*\))?\s*:",
        r"sub\s*total",
    ]
    vat_labels = [
        r"tong\s*tien\s*thue\s*gtgt",
        r"tien\s*thue\s*gtgt",
        r"tien\s*thue\s*(?:\([^)]*\))?\s*:",
        r"thue\s*gtgt\s*(?:\([^)]*\))?\s*:",
        r"vat\s*amount",
    ]

    total = _extract_amount_by_labels(lines_sorted, total_labels, exclude_patterns=[r"bang\s*chu"])
    if total == 0:
        total = _extract_amount_by_labels(lines_raw, total_labels, exclude_patterns=[r"bang\s*chu"])

    subtotal = _extract_amount_by_labels(lines_sorted, subtotal_labels, exclude_patterns=[r"bang\s*chu"])
    if subtotal == 0:
        subtotal = _extract_amount_by_labels(lines_raw, subtotal_labels, exclude_patterns=[r"bang\s*chu"])

    vat = _extract_amount_by_labels(lines_sorted, vat_labels, exclude_patterns=[r"thue\s*suat\s*gtgt\s*:\s*\d+\s*%$"])
    if vat == 0:
        vat = _extract_amount_by_labels(lines_raw, vat_labels, exclude_patterns=[r"thue\s*suat\s*gtgt\s*:\s*\d+\s*%$"])

    # Trường hợp dòng gộp "Thuế suất GTGT: 8%    Tiền thuế GTGT: 93.333"
    if vat == 0:
        for ln in lines_sorted + lines_raw:
            nl = _strip_accents(ln)
            m = re.search(r"tien\s*thue\s*(?:gtgt)?(?:\s*\([^)]*\))?\s*[:.]?(.*)$", nl)
            if m:
                cands = _extract_money_candidates(ln[m.start(1):])
                if cands:
                    vat = cands[-1]
                    break

    # Trường hợp hóa đơn Vé tàu / Hóa đơn bán hàng đơn giản có "Giá vé:" hoặc "Thành tiền:"
    if total == 0:
        fallback_total = _extract_amount_by_labels(
            lines_sorted,
            [r"gia\s*ve", r"tong\s*cong", r"thanh\s*tien"],
            exclude_patterns=[r"bang\s*chu", r"chua\s*thue"],
        )
        if fallback_total > 0:
            total = fallback_total

    # Đồng bộ số thiếu giữa Tiền hàng / VAT / Tổng cộng (vẫn giữ số chết)
    if total == 0 and (subtotal > 0 or vat > 0):
        total = subtotal + vat
    if subtotal == 0 and total > 0:
        subtotal = max(0, total - vat)
    if vat == 0 and total > subtotal > 0:
        vat = total - subtotal

    # 4. TÊN NGƯỜI BÁN & PHÂN LOẠI TỰ ĐỘNG
    seller = ""
    for idx, ln in enumerate(lines_sorted[:30]):
        nl = _strip_accents(ln)
        m = re.search(r"(?:don\s*vi\s*ban\s*hang|ten\s*don\s*vi\s*ban|nguoi\s*ban|seller)\s*(?:\([^)]*\))?\s*[:.]\s*(.+)", nl)
        if m:
            seller = ln[m.start(1):].strip()
            break
    if not seller:
        for ln in lines_sorted[:12]:
            nl = _strip_accents(ln)
            if any(k in nl for k in ["cong ty", "nha hang", "khach san", "ho kinh doanh", "quan ", "duong sat", "hotel", "resort"]):
                if "thong tin tin hieu" not in nl and "ttth" not in nl:
                    seller = ln.strip()
                    break

    # Lấy phần nội dung để đoán loại (loại bỏ tên công ty người mua để khỏi bị nhầm từ "đường sắt" của chính công ty mua!)
    lines_for_guess = []
    for ln in lines_sorted:
        nl = _strip_accents(ln)
        # Bỏ qua dòng chứa thông tin người mua (Công ty CP TTTH Đường sắt Sài Gòn)
        if any(buyer_kw in nl for buyer_kw in ["ttth", "thong tin tin hieu", "don vi mua", "nguoi mua hang", "ten don vi: cong ty cp"]):
            continue
        lines_for_guess.append(ln)

    guess_text = f"{seller} {' '.join(lines_for_guess)}"
    category, suggested_desc = guess_category(guess_text, filename)

    source_info = f"{filename}" + (f" — {seller}" if seller else "")
    if len(full_sorted.strip()) < 25:
        source_info = f"{filename} (PDF ảnh scan — chưa có lớp chữ, vui lòng nhập tay)"

    return {
        "category": category,
        "number": inv_number,
        "date": inv_date,
        "desc": suggested_desc,
        "code": "",
        "subtotal": subtotal,
        "vat": vat,
        "total": total,
        "note": "",
        "source_info": source_info,
    }


def parse_pdf_file(raw_bytes: bytes, filename: str = "") -> Tuple[List[Dict[str, Any]], List[str]]:
    """Đọc file PDF hóa đơn (ưu tiên XML nhúng trong PDF, hỗ trợ 1 PDF chứa 1 hoặc nhiều hóa đơn)."""
    if fitz is None:
        return [], ["Chưa cài thư viện đọc PDF (PyMuPDF). Chạy: pip install pymupdf"]

    errors: List[str] = []
    doc = fitz.open(stream=raw_bytes, filetype="pdf")
    try:
        # 1. Kiểm tra nếu PDF có nhúng sẵn file XML hóa đơn điện tử -> đọc XML chính xác 100%
        xml_items: List[Dict[str, Any]] = []
        try:
            for emb_name in doc.embfile_names():
                if emb_name.lower().endswith(".xml"):
                    try:
                        emb_bytes = doc.embfile_get(emb_name)
                        xml_items.append(parse_einvoice_xml(emb_bytes, f"{filename} ({emb_name})"))
                    except Exception:
                        pass
        except Exception:
            pass

        if xml_items:
            return xml_items, errors

        if doc.page_count == 0:
            return [], [f"{filename}: File PDF không có trang nào."]

        # 2. Đọc text từng trang
        pages_sorted = [page.get_text("text", sort=True) for page in doc]
        pages_raw = [page.get_text("text") for page in doc]

        # Kiểm tra xem có phải PDF ghép nhiều hóa đơn độc lập (mỗi trang là 1 hóa đơn riêng) hay không
        if doc.page_count > 1:
            per_page_items = []
            distinct_totals = 0
            distinct_numbers = set()
            for idx in range(doc.page_count):
                item = _parse_pdf_text_single_invoice(pages_sorted[idx], pages_raw[idx], f"{filename} (Trang {idx + 1})")
                per_page_items.append(item)
                if item["total"] > 0:
                    distinct_totals += 1
                if item["number"]:
                    distinct_numbers.add(item["number"])

            # Nếu có >= 2 trang có số tiền tổng riêng VÀ có >= 2 số hóa đơn khác nhau -> mỗi trang là 1 hóa đơn
            if distinct_totals >= 2 and len(distinct_numbers) >= 2:
                return [it for it in per_page_items if it["total"] > 0 or it["number"]], errors

        # Mặc định: toàn bộ các trang thuộc về 1 hóa đơn duy nhất
        combined_sorted = "\n".join(pages_sorted)
        combined_raw = "\n".join(pages_raw)
        item = _parse_pdf_text_single_invoice(combined_sorted, combined_raw, filename)
        if len(combined_sorted.strip()) < 25:
            errors.append(f"{filename}: File PDF dạng ảnh scan không có lớp text — đã tạo dòng trống để bạn nhập bổ sung.")
        return [item], errors
    finally:
        doc.close()


def parse_zip_of_files(raw_bytes: bytes) -> Tuple[List[Dict[str, Any]], List[str]]:
    items = []
    errors = []
    with zipfile.ZipFile(io.BytesIO(raw_bytes)) as zf:
        for info in zf.infolist():
            if info.is_dir():
                continue
            low = info.filename.lower()
            if low.endswith(".xml"):
                try:
                    items.append(parse_einvoice_xml(zf.read(info.filename), info.filename))
                except Exception as exc:
                    errors.append(f"{info.filename}: {exc}")
            elif low.endswith(".pdf"):
                try:
                    p_items, p_errs = parse_pdf_file(zf.read(info.filename), info.filename)
                    items.extend(p_items)
                    errors.extend(p_errs)
                except Exception as exc:
                    errors.append(f"{info.filename}: {exc}")
            elif low.endswith(".zip"):
                try:
                    sub_items, sub_errs = parse_zip_of_files(zf.read(info.filename))
                    items.extend(sub_items)
                    errors.extend(sub_errs)
                except Exception as exc:
                    errors.append(f"{info.filename}: {exc}")
    return items, errors


def _detect_columns(headers: List[str]) -> Dict[str, int]:
    """Dò vị trí các cột trong file Excel/CSV hóa đơn."""
    col_map: Dict[str, int] = {}
    for idx, raw_h in enumerate(headers):
        h = _strip_accents(raw_h).strip()
        if not h:
            continue
        if "number" not in col_map and any(k in h for k in ["so hd", "so hoa don", "so chung tu", "shdon", "invoice no"]):
            col_map["number"] = idx
        elif "date" not in col_map and any(k in h for k in ["ngay hd", "ngay lap", "ngay hoa don", "ngay chung tu", "nlap", "ngay"]):
            col_map["date"] = idx
        elif "desc" not in col_map and any(k in h for k in ["dien giai", "noi dung", "hang hoa", "dich vu", "ten nguoi ban", "nguoi ban"]):
            col_map["desc"] = idx
        elif "seller" not in col_map and any(k in h for k in ["ten nguoi ban", "nguoi ban", "nha cung cap"]):
            col_map["seller"] = idx
        elif "code" not in col_map and any(k in h for k in ["ma cp", "ma chi phi"]):
            col_map["code"] = idx
        elif "subtotal" not in col_map and any(k in h for k in ["tien hang", "chua thue", "truoc thue", "thanh tien chua", "tien truoc"]):
            col_map["subtotal"] = idx
        elif "vat" not in col_map and any(k in h for k in ["vat", "tien thue", "thue gtgt", "gtgt"]):
            col_map["vat"] = idx
        elif "total" not in col_map and any(k in h for k in ["cong", "tong tien", "tong thanh toan", "so tien", "thanh toan"]):
            col_map["total"] = idx
        elif "note" not in col_map and any(k in h for k in ["ghi chu", "note"]):
            col_map["note"] = idx
    return col_map


def parse_tabular_rows(rows: List[List[Any]], filename: str = "") -> List[Dict[str, Any]]:
    """Chuyển đổi bảng Excel/CSV thành danh sách hóa đơn."""
    header_idx = -1
    col_map: Dict[str, int] = {}

    for i, row in enumerate(rows[:30]):
        # Gộp 2 dòng liên tiếp (vì bảng kê BK/01 có header 2 dòng: Chứng từ / Số HĐ - Ngày HĐ)
        merged_headers = []
        next_row = rows[i + 1] if i + 1 < len(rows) else []
        max_len = max(len(row), len(next_row))
        for c in range(max_len):
            a = str(row[c]).strip() if c < len(row) and row[c] is not None else ""
            b = str(next_row[c]).strip() if c < len(next_row) and next_row[c] is not None else ""
            merged_headers.append(f"{a} {b}".strip())

        single_map = _detect_columns([str(x or "") for x in row])
        if len(single_map) >= 3 and ("total" in single_map or "subtotal" in single_map):
            header_idx = i
            col_map = single_map
            break

        merged_map = _detect_columns(merged_headers)
        if len(merged_map) >= 3 and ("total" in merged_map or "subtotal" in merged_map):
            header_idx = i + 1
            col_map = merged_map
            break

    # Nếu không thấy header rõ ràng, dùng thứ tự mặc định: Số HĐ | Ngày | Diễn giải | Tiền hàng | VAT | Cộng | Ghi chú
    if header_idx == -1:
        col_map = {"number": 0, "date": 1, "desc": 2, "subtotal": 3, "vat": 4, "total": 5, "note": 6}
        start_row = 0
    else:
        start_row = header_idx + 1

    results = []
    for row in rows[start_row:]:
        joined = _strip_accents(" ".join(str(x or "") for x in row))
        if not joined.strip():
            continue
        # Dừng nếu gặp dòng tổng cộng hoặc bảng cũ
        if any(stop in joined for stop in ["tong cong", "cong thanh toan", "so tien bang chu", "giam doc"]):
            break

        def get_cell(key: str):
            idx = col_map.get(key)
            if idx is None or idx >= len(row):
                return ""
            return row[idx]

        number = str(get_cell("number") or "").strip()
        if number.endswith(".0") and number[:-2].isdigit():
            number = number[:-2]
        inv_date = _format_date(get_cell("date"))
        raw_desc = str(get_cell("desc") or "").strip()
        seller = str(get_cell("seller") or "").strip()
        code = str(get_cell("code") or "").strip()
        note = str(get_cell("note") or "").strip()

        # Bỏ qua dòng Giấy đi đường khi import từ bảng kê cũ
        if "giay di duong" in _strip_accents(raw_desc) or "phu cap luu tru" in _strip_accents(raw_desc):
            continue

        subtotal = _parse_int(get_cell("subtotal"))
        vat = _parse_int(get_cell("vat"))
        total = _parse_int(get_cell("total"))

        if total == 0 and (subtotal > 0 or vat > 0):
            total = subtotal + vat
        if subtotal == 0 and total > 0:
            subtotal = max(0, total - vat)

        if total == 0 and not number:
            continue

        category, default_desc = guess_category(f"{raw_desc} {seller} {note}")
        desc = raw_desc or default_desc

        results.append({
            "category": category,
            "number": number,
            "date": inv_date,
            "desc": desc,
            "code": code,
            "subtotal": subtotal,
            "vat": vat,
            "total": total,
            "note": note,
            "source_info": seller or raw_desc or filename,
        })

    return results


def parse_excel_file(raw_bytes: bytes, filename: str = "") -> List[Dict[str, Any]]:
    wb = openpyxl.load_workbook(io.BytesIO(raw_bytes), data_only=True)
    all_items: List[Dict[str, Any]] = []
    for ws in wb.worksheets:
        rows = []
        for row in ws.iter_rows(values_only=True):
            rows.append(list(row))
        all_items.extend(parse_tabular_rows(rows, f"{filename} ({ws.title})"))
    return all_items


def parse_csv_file(raw_bytes: bytes, filename: str = "") -> List[Dict[str, Any]]:
    text = raw_bytes.decode("utf-8-sig", errors="replace")
    # Đoán delimiter (comma, semicolon, hoặc tab)
    first_line = text.splitlines()[0] if text.splitlines() else ""
    delimiter = "\t" if "\t" in first_line else (";" if first_line.count(";") > first_line.count(",") else ",")
    reader = csv.reader(io.StringIO(text), delimiter=delimiter)
    rows = [r for r in reader]
    return parse_tabular_rows(rows, filename)


def import_uploaded_file(filename: str, raw_bytes: bytes) -> Tuple[List[Dict[str, Any]], List[str]]:
    low = (filename or "").lower()
    errors: List[str] = []
    try:
        if low.endswith(".pdf"):
            return parse_pdf_file(raw_bytes, filename)
        if low.endswith(".xml"):
            return [parse_einvoice_xml(raw_bytes, filename)], errors
        if low.endswith(".zip"):
            return parse_zip_of_files(raw_bytes)
        if low.endswith(".xlsx") or low.endswith(".xlsm"):
            return parse_excel_file(raw_bytes, filename), errors
        if low.endswith(".csv") or low.endswith(".tsv") or low.endswith(".txt"):
            return parse_csv_file(raw_bytes, filename), errors
        errors.append(f"Chưa hỗ trợ định dạng tệp: {filename} (hỗ trợ .pdf, .xml, .zip, .xlsx, .csv)")
        return [], errors
    except Exception as exc:
        errors.append(f"Lỗi đọc tệp {filename}: {exc}")
        return [], errors