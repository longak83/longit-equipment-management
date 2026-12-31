# -*- coding: utf-8 -*-
"""Chuyển đổi số tiền sang chữ tiếng Việt chuẩn hành chính / kế toán."""


def number_to_vietnamese_words(amount) -> str:
    try:
        n = int(round(abs(float(amount or 0))))
    except (TypeError, ValueError):
        n = 0

    if n == 0:
        return "Không đồng."

    digits = ["không", "một", "hai", "ba", "bốn", "năm", "sáu", "bảy", "tám", "chín"]
    units = ["", " nghìn", " triệu", " tỷ", " nghìn tỷ", " triệu tỷ"]

    def read_three(num: int, show_zero_hundred: bool) -> str:
        h = num // 100
        t = (num % 100) // 10
        u = num % 10
        parts = []

        if h > 0 or show_zero_hundred:
            parts.append(f"{digits[h]} trăm")
            if t == 0 and u > 0:
                parts.append("lẻ")

        if t > 1:
            parts.append(f"{digits[t]} mươi")
            if u == 1:
                parts.append("mốt")
            elif u == 5:
                parts.append("lăm")
            elif u > 0:
                parts.append(digits[u])
        elif t == 1:
            parts.append("mười")
            if u == 5:
                parts.append("lăm")
            elif u > 0:
                parts.append(digits[u])
        elif u > 0:
            parts.append(digits[u])

        return " ".join(parts)

    groups = []
    temp = n
    while temp > 0:
        groups.append(temp % 1000)
        temp //= 1000

    result_parts = []
    for idx in range(len(groups) - 1, -1, -1):
        g = groups[idx]
        if g > 0:
            show_zero = idx < len(groups) - 1
            result_parts.append(read_three(g, show_zero) + units[idx])

    text = " ".join(result_parts).strip()
    while "  " in text:
        text = text.replace("  ", " ")
    return text[0].upper() + text[1:] + " đồng."