#!/usr/bin/env python3
# Checker for the workbooks t/write_table.xlsx.parts.python.t freezes.
#
# Run (from the worktree root, after `make`), with openpyxl 3.1.5 installed:
#
#   perl -Iblib/lib -Iblib/arch t/write_table.xlsx.parts.python.t --dump /tmp/parts > /tmp/parts.txt
#   python3 t/write_table.xlsx.parts.python.py /tmp/parts/*.xlsx
#
# The first command writes the four workbooks and prints their parts in the
# test's __DATA__ format.  This script fails if any part is not well-formed XML
# or any member's CRC-32 is wrong, and otherwise prints, for each workbook, the
# sheet names, openpyxl's freeze pane, the document creator and description,
# and every cell's data type ('s' string, 'n' number or empty) and value, which
# the test freezes in %openpyxl.
import sys
import zipfile
import xml.etree.ElementTree as ET
import openpyxl

for path in sys.argv[1:]:
    z = zipfile.ZipFile(path)
    bad = z.testzip()
    if bad is not None:
        sys.exit("%s: bad CRC in %s" % (path, bad))
    for name in z.namelist():
        ET.fromstring(z.read(name))
    wb = openpyxl.load_workbook(path)
    print("#", path.rsplit("/", 1)[-1], wb.sheetnames,
          repr(wb.properties.creator), repr(wb.properties.description))
    for ws in wb.worksheets:
        print("## %r freeze=%r" % (ws.title, ws.freeze_panes))
        for row in ws.iter_rows():
            print("  ", [(c.data_type, c.value) for c in row])
