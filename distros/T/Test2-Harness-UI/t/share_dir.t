# Test origin: AI
use Test2::V0;

use File::Copy qw/copy/;
use File::Path qw/make_path/;
use File::Temp qw/tempdir/;
use Test2::Harness::UI::Util;

# A copy of Util.pm in a directory laid out like a checkout, loaded in a new perl ahead of the real lib.
my $root = tempdir(CLEANUP => 1);
make_path("$root/lib/Test2/Harness/UI", "$root/share/templates", "$root/work/share/templates");
copy($INC{'Test2/Harness/UI/Util.pm'}, "$root/lib/Test2/Harness/UI/Util.pm") or die "copy: $!";

my $share = sub {
    my ($call, $dev) = @_;
    local $ENV{T2_HARNESS_UI_ENV} = $dev ? 'dev' : '';

    my $code = "use Test2::Harness::UI::Util; chdir('$root/work') or die; print eval { $call } // 'error'";
    open(my $perl, '-|', $^X, "-I$root/lib", (map { "-I$_" } grep { !ref } @INC), '-e', $code) or die "perl: $!";
    return join '' => <$perl>;
};

like($share->(q{share_dir('templates')}), qr/^(?!\Q$root\E)/, "without its templates, the share directory beside lib is not used");

open(my $fh, '>', "$root/share/templates/view.tx") or die "open: $!";

is($share->(q{share_dir('templates')}),          "$root/share/templates",         "a checkout's share directory beside lib is used");
is($share->(q{share_file('templates/view.tx')}), "$root/share/templates/view.tx", "and its files");
is($share->(q{share_file('templates/none.tx')}), 'error',                         "a file missing from it croaks");

is($share->(q{share_dir('templates')}, 1), 'share/templates', "dev mode uses share/ under the current directory");

done_testing;
