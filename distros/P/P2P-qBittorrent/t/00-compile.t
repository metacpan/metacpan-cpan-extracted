use v5.36;
use Test::More;

for my $mod (qw(
    P2P::qBittorrent
    P2P::qBittorrent::Client
    P2P::qBittorrent::Torrent
    P2P::qBittorrent::File
)) {
    use_ok($mod);
}

done_testing;
