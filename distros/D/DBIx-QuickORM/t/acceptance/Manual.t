# Test origin: AI
use Test2::Require::AuthorTesting;
use Test2::V0;

use File::Find();

use DBIx::QuickORM::Manual();

open(my $fh, '<', $INC{'DBIx/QuickORM/Manual.pm'}) or die "Could not read the manual index: $!";
my @pages = map { m/^=item (?:\* )?L<(DBIx::QuickORM::Manual::[\w:]+)>/ ? $1 : () } <$fh>;

ok(scalar(@pages),       "The index lists pages");
ok(eval "require $_; 1", "$_ is there") || diag($@) for @pages;

# Every manual page is in the index.
my %listed = map { $_ => 1 } @pages;
(my $dir = $INC{'DBIx/QuickORM/Manual.pm'}) =~ s/\.pm\z//;
File::Find::find(
    {
        no_chdir => 1,
        wanted   => sub {
            return unless m{\Q$dir\E/(.+)\.pm\z};
            (my $page = "DBIx::QuickORM::Manual::$1") =~ s{/}{::}g;
            ok($listed{$page}, "The index lists $page");
        }
    },
    $dir
);

done_testing;
