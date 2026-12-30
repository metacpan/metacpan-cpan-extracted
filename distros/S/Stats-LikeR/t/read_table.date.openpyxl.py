#!/usr/bin/env python3
# Prints the @serial table of t/read_table.date.R.openpyxl.t; the test never runs
# this.  Run it from any directory with openpyxl installed:
#
#   python3 t/read_table.date.openpyxl.py
#
# Last run 2026-12-28 with openpyxl 3.1.5.  Each line is a serial number, then the
# date openpyxl.utils.datetime.from_excel(), which pandas.read_excel() reads
# dates through, makes of it in the 1900 and in the 1904 system.  A time of day
# alone (from_excel() returns a datetime.time) is printed as undef.
import datetime

from openpyxl.utils.datetime import MAC_EPOCH, WINDOWS_EPOCH, from_excel

SERIAL = ['1', '2', '31', '32', '58', '59', '59.5', '61', '366', '367', '1462', '25569',
	'36585', '36586', '45351', '46341', '46341.0', '4.6341E4', '46341.5625',
	'46341.114583333336', '42370.114931712966', '46341.999999999', '46341.99999',
	'73109', '73110', '2957003', '2958465', '2958465.75']


def text(serial, epoch):
	try:
		d = from_excel(float(serial), epoch)
	except OverflowError:
		return 'undef'
	if not isinstance(d, datetime.datetime):
		return 'undef'
	s = d.date().isoformat()
	if d.time() != datetime.time():
		s += d.strftime('T%H:%M:%S')
		if d.microsecond:
			s += ('.%06d' % d.microsecond).rstrip('0')
	return "'%s'" % s


for v in SERIAL:
	print("\t['%s', %s, %s]," % (v, text(v, WINDOWS_EPOCH), text(v, MAC_EPOCH)))
