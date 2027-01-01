use strict;
use warnings;
use File::Find;
use Test::More;
my @cgi;
find(sub {push @cgi,$File::Find::name if /\.cgi\z/ && -f $_},qw(cgi-bin examples));
my @expected = (
    (map { my $target=$_; map { "cgi-bin/$target/ultimate/$_.cgi" } qw(hello status conference santa guestbook diagnostics prg) } qw(c64 c64u)),
    (map { "cgi-bin/pet40/petdisk-max/$_.cgi" } qw(conference pilot santa santa-write petdisk guestbook)),
    (map { "cgi-bin/x16/meatloaf/$_.cgi" } qw(conference echo santa guestbook hello status diagnostics)),
    (map { my $target=$_; map { "cgi-bin/$target/meatloaf/$_.cgi" } qw(hello conference status diagnostics) } qw(vic20 c64 c64u c128)),
    (map { my $target=$_; map { "cgi-bin/$target/meatloaf/$_.cgi" } qw(santa guestbook) } qw(c64 c128)),
    (map { "cgi-bin/$_.cgi" } qw(hello hello-world catalog x16files perl128)),
    (map { "cgi-bin/web/$_.cgi" } qw(santa guestbook)),
    (map { "cgi-bin/x16/serialcard/$_.cgi" }
        qw(catalog christmas conference guestbook hello-world pod readings santa talk wikipedia x16files)),
    (map { "examples/$_.cgi" } qw(hello meatloaf pcc-demo-c64 pcc-demo-pet petdisk-max standalone-x16-conference standalone-x16-music standalone-pet-pilot standalone-meatloaf-files standalone-petdisk-files)),
);
is_deeply [sort @cgi], [sort @expected], 'all supported CGI drivers are present';
for my $f (sort @cgi) {
    open my $in,'<',$f or die "$f: $!";
    local $/;my $s=<$in>;
    like $s,qr/^#!.*\n# SPDX-License-Identifier: MIT\n#m?/,"$f MIT header after shebang";
    like $s,qr/Permission is hereby granted, free of charge/,"$f complete permission notice";
    like $s,qr/THE SOFTWARE IS PROVIDED "AS IS"/,"$f warranty notice";
}
done_testing;
