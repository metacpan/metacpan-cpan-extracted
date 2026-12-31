use strict;
use warnings;
use Test::More;
use File::Find qw(find);
use PDL::Doc;

# pdldoc lists a function only if it is a =head2 under =head1 FUNCTIONS or
# METHODS, and shows a description only if a =for ref line follows.

my @files;
find({ no_chdir => 1, wanted => sub { push @files, $_ if /\.pm\z/ && !m{/Demos/} } }, 'lib');

for my $file (sort @files) {
    open my $fh, '<', $file or die "Cannot open $file: $!";
    my $code = do { local $/; <$fh> };
    close $fh;
    $code =~ s/^__END__$.*//ms;
    $code =~ s/^=[a-z].*?^=cut$//gms;
    my ($module) = $code =~ /^package\s+([\w:]+)/m;
    my @subs = $code =~ /^sub\s+([a-z]\w*)/gm;

    my $doc = PDL::Doc->new;
    $doc->scan($file);
    my $found = $doc->gethash;
    my @undocumented = grep { !length($found->{$_}{$module}{Ref} // '') } @subs;
    is(join(' ', @undocumented), '', "pdldoc describes every public function of $module");
}

done_testing;
