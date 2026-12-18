use strict;
use warnings;
use Test::More;
use File::Find;

# Fails if a CVS auto-update keyword comes back into the code.
# The pattern is built in pieces so this file does not match itself.
my $kw = join '|',
    map { quotemeta } qw(Id Header Revision Date Author Source Log RCSfile Name);
my $re = qr/\$(?:$kw)(?::[^\$]*)?\$/;

my @files;
for my $dir (qw(lib bin t)) {
    next unless -d $dir;
    find( sub { push @files, $File::Find::name if -f }, $dir );
}
push @files, 'Makefile.PL';

for my $file ( sort @files ) {
    open my $fh, '<', $file or die "Cannot read $file: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    my @hits = $text =~ /($re)/g;
    ok( !@hits, "no CVS keywords in $file" ) or diag "found: @hits";
}

done_testing();
