#!/usr/bin/perl
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Brett Estrade
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/../../../lib";
use PETSGI::BrowserInfo qw(browser_info);
exit if browser_info(
    standalone_id=>'petdisk-files', standalone_note=>'Requires a dedicated private file directory; read-only by default.',
    title=>'PETdisk MAX file service',
    description=>'Perl counterpart to Bitfixer petdisk.php, serving a dedicated PRG, SEQ and D64 directory.',
    platform=>'pet40',device=>8,program=>'HELLO',file_service=>1,
);
use PETSGI;
use PETSGI::App::PETdiskFiles;
my $root=$ENV{PETSGI_PETDISK_ROOT} || "$RealBin/../../../petdisk-files";
my $write=($ENV{PETSGI_PETDISK_WRITE}//'') eq '1';
PETSGI->run(binding=>'petdisk-max',app=>PETSGI::App::PETdiskFiles->new(
    root=>$root,read_only=>!$write,profile=>'petdisk-max',include_dirs=>0,
));
