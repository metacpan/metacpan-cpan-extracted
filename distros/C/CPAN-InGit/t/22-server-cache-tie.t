use FindBin;
use lib "$FindBin::Bin/lib";
use Test2AndUtils;
use File::Temp;
use Test::Mojo;
use Tie::Hash;
use v5.36;

# Stand-in for Tree::RB::XS, which is optional, so that the code using it is tested whether or
# not it is installed.  This must be loaded before the Server first creates a cache.
my @tied;
BEGIN {
   package Tree::RB::XS {
      our $VERSION= '0.25';
      our @ISA= ('Tie::StdHash');
      sub TIEHASH($class, %opts) { push @tied, \%opts; bless {}, $class }
   }
   $INC{'Tree/RB/XS.pm'}= __FILE__;
}
use CPAN::InGit;
# Let CPAN::InGit load Net::SSLeay before Git::Raw (p5-Git-Raw#231).
use Git::Raw;
use CPAN::InGit::Server;

my $dir= File::Temp->newdir;
my $repo= CPAN::InGit->new(repo => Git::Raw::Repository->init($dir, 1));
$repo->create_archive_tree('main');

# [ mount options, expected recent_limit (or undef for a plain hash) ]
for (
   [ [], undef ],                                         # branches only: no limit by default
   [ [ serve_commits => 1 ], 20 ],                        # otherwise 20
   [ [ serve_tags => 1, tree_cache_limit => 5 ], 5 ],
   [ [ tree_cache_limit => 5 ], 5 ],
   [ [ serve_commits => 1, tree_cache_limit => 0 ], undef ],
) {
   my ($opts, $limit)= @$_;
   my $label= join(' ', @$opts) || 'defaults';
   @tied= ();
   my $t= Test::Mojo->new('Mojolicious');
   ok( lives { CPAN::InGit::Server->mount($t->app->routes->any('/'), $repo, app => $t->app, @$opts) },
      "mount with $label" ) or note $@;
   is( \@tied, defined $limit? [ { track_recent => 1, lookup_updates_recent => 1, recent_limit => $limit } ] : [],
      defined $limit? "cache uses Tree::RB::XS with limit $limit" : 'no limit, so a plain hash' );
   $t->get_ok('/main/modules/')->status_is(200);
}

done_testing;
