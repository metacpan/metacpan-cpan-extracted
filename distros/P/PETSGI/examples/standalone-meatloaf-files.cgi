#!/usr/bin/env perl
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
use 5.016;
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../lib";
use CGI::Tiny;
use PETSGI;
use PETSGI::App::Files;
use PETSGI::Binding::Meatloaf;
use PETSGI::BrowserInfo qw(browser_info);
use File::Spec;

# EDIT THESE TWO SETTINGS AFTER UPLOADING. Never expose your home directory.
my $root = $ENV{PETSGI_ROOT} // '/home/ACCOUNT/petsgi-files';
my $allow_write = 0; # 1 only on an access-controlled PRIVATE service.
exit if browser_info(
    standalone_id=>'meatloaf-files', standalone_note=>'Requires a dedicated private file directory; read-only by default.',title=>'Meatloaf file service',
    description=>'Perl network disk work-alike. Configure a dedicated directory. Read-only by default.',
    platform=>'meatloaf',device=>8,machine=>'Commodore IEC',target_id=>'c64',disk_service=>1);
unless (File::Spec->file_name_is_absolute($root) && -d $root &&
        $root ne '/' && $root ne '/home/ACCOUNT/petsgi-files') {
    cgi { $_->set_response_status(503); $_->render(text=>'Configure a dedicated PETSGI_ROOT directory first.'); };
    exit;
}
PETSGI->run(binding=>PETSGI::Binding::Meatloaf->new(base_path=>$ENV{SCRIPT_NAME} || ''),app=>PETSGI::App::Files->new(
    root=>$root,profile=>'meatloaf',read_only=>!$allow_write,
));
