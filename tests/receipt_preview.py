#!/usr/bin/env python3
"""Shows what the standard receipt looks like (same layout rules as lib/core/receipt.dart) and checks no line is wider than 32."""
import re
C = 32
fmt = lambda n: f"{n:,}"
def wrap(s, w=C):
    out, line = [], ""
    for word in s.split():
        while len(word) > w:
            if line: out.append(line); line = ""
            out.append(word[:w]); word = word[w:]
        if not line: line = word
        elif len(line) + 1 + len(word) <= w: line += " " + word
        else: out.append(line); line = word
    if line: out.append(line)
    return out
center = lambda s: s.strip() if len(s.strip()) >= C else " " * ((C - len(s.strip())) // 2) + s.strip()
def row(l, r):
    gap = C - len(l) - len(r)
    if gap >= 1: return l + " " * gap + r
    keep = C - len(r) - 1
    return f"{l[:keep]} {r}" if keep > 0 else r
def receipt(shop, phone, addr, no, when, cashier, customer, lines, paid, credit, footer="Thank you!", fiscal=None):
    o = [center(x) for x in wrap(shop.upper())]
    if phone: o.append(center("Tel " + phone))
    o += [center(x) for x in wrap(addr)]
    o += ["-" * C, row("RECEIPT", "No. " + no), when, "Cashier: " + cashier]
    if customer: o.append("Customer: " + customer)
    o.append("-" * C); disc = 0; total = 0
    for name, qty, unit, gross, d in lines:
        disc += d; total += gross - d; o += wrap(name)
        o.append(row(f"  {qty} x {fmt(unit)}" if unit else f"  {qty}", fmt(gross)))
    o.append("-" * C)
    if disc: o += [row("Subtotal", fmt(total + disc)), row("Discount", "-" + fmt(disc))]
    o.append(row("TOTAL UGX", fmt(total)))
    for m, a in paid.items(): o.append(row(m, fmt(a)))
    if credit: o.append(row("Credit", fmt(credit)))
    if fiscal: o += ["-" * C, row("VAT 18% incl.", fmt(fiscal[0])), "FDN: " + fiscal[1], "Verify code: " + fiscal[2]]
    o += ["-" * C] + [center(x) for x in wrap(footer)]
    return "\n".join(o) + "\n"
if __name__ == "__main__":
    r = receipt("Kato Hardware & General Store", "0772 123 456", "Plot 12, Kampala Road, Kampala", "R261220-7K2F", "20 Dec 2026, 14:05", "Sarah", "Mama Joy",
        [("Sport shoe (Black, 40)", 2, 85000, 170000, 10000), ("Cement 50kg bag", 1, 32000, 32000, 0), ("Nails 3 inch 1kg", "1.5 kg", None, 9000, 0)],
        {"Cash": 100000, "Mobile money": 51000}, 50000, "Thank you for shopping with us!", (23085, "1234567890123", "A1B2C3D4"))
    print(r)
    assert all(len(x) <= C for x in r.splitlines()), "a line is wider than 32"
    print("widest line:", max(len(x) for x in r.splitlines()), "columns - OK")
