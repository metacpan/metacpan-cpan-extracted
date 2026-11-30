use v5.40;
use strict;
use warnings;
use File::Temp      qw[tempdir];
use Game::PhysicsFS qw[:all];

# Acme::Parataxis is optional: it lets a game load assets cooperatively while
# other fibers keep running. Without it the same work is done synchronously.
my $have_fibers = eval { require Acme::Parataxis; 1 };
if ($have_fibers) {
    Acme::Parataxis->import(qw[:all]);
}
my $dir = tempdir( CLEANUP => 1 );
for my $name (qw[player.png level.map theme.ogg]) {
    open my $fh, '>:raw', "$dir/$name" or die $!;
    print {$fh} "data for $name";
    CORE::close($fh);
}
init($0);
mount( $dir, '/game', 1 );
setWriteDir($dir);
my @assets   = map {"/game/$_"} @{ EnumerateFiles('/game') };
my $load_all = sub {
    return { map { $_ => ReadFile($_) } @assets };
};
my $assets;
if ($have_fibers) {
    my $loader = fiber( sub { $load_all->() } );
    $assets = async( sub { await($loader) } );
}
else {
    $assets = $load_all->();
}
say "Loaded " . scalar( keys %$assets ) . " assets:";
say "  $_ (" . length( $assets->{$_} ) . " bytes)" for sort keys %$assets;
deinit();
