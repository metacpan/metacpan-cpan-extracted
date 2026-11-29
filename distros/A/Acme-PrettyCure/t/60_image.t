use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;
use File::Temp qw(tempdir);
use File::Spec;

# The image of a girl is fetched once and kept in the cache (Acme::PrettyCure::Image) (#8). HTTP is a
# mock here: nothing goes out.

use Acme::PrettyCure;
use Acme::PrettyCure::Image;

# Answers every get with the same response, and counts them.
package MockHTTP {
    sub new  ($class, %res) { bless { res => \%res, urls => [] }, $class }
    sub get  ($self, $url)  { push $self->{urls}->@*, $url; return $self->{res} }
    sub urls ($self)        { $self->{urls}->@* }
}

my $cache = tempdir(CLEANUP => 1);
my $url   = 'https://www.toei-anim.co.jp/tv/test/girl.png';

my $http  = MockHTTP->new(success => 1, status => 200, reason => 'OK', content => "PNG bytes");
my $image = Acme::PrettyCure::Image->new(url => $url, http => $http, cache_dir => $cache);
is($image->bytes,   'PNG bytes', 'the bytes are fetched');
is([ $http->urls ], [$url],      'from the URL');
like($image->cache_file, qr/\.png\z/, 'the cache file keeps the extension');
ok(-s $image->cache_file, 'and is written');

my $again = MockHTTP->new(success => 0, status => 599, reason => 'should not be asked');
is(Acme::PrettyCure::Image->new(url => $url, http => $again, cache_dir => $cache)->bytes,
    'PNG bytes', 'the second time, from the cache');
is([ $again->urls ], [], 'without fetching');

my $missing = Acme::PrettyCure::Image->new(
    url       => 'https://www.toei-anim.co.jp/tv/test/missing.jpg',
    http      => MockHTTP->new(success => 0, status => 404, reason => 'Not Found'),
    cache_dir => $cache,
);
like(
    dies { $missing->bytes },
    qr{\Acan't get https://www.toei-anim.co.jp/tv/test/missing.jpg: 404 Not Found},
    'a failed fetch dies'
);
ok(!-e $missing->cache_file, 'and leaves nothing in the cache');

{
    local $ENV{XDG_CACHE_HOME} = '/xdg/cache';
    is(
        Acme::PrettyCure::Image::default_cache_dir(),
        File::Spec->catdir('/xdg/cache', 'acme-prettycure'),
        'XDG_CACHE_HOME'
    );
    local $ENV{XDG_CACHE_HOME} = '';
    local $ENV{HOME}           = '/home/mana';
    local $ENV{LOCALAPPDATA}   = 'C:/Users/mana/AppData/Local';
    is(
        Acme::PrettyCure::Image::default_cache_dir(),
        $^O eq 'MSWin32'
        ? File::Spec->catdir('C:/Users/mana/AppData/Local', 'acme-prettycure')
        : File::Spec->catdir('/home/mana', '.cache', 'acme-prettycure'),
        'else %LOCALAPPDATA% on Windows, ~/.cache elsewhere'
    );
}

# A girl with no image.
my ($echo) = Acme::PrettyCure->_get('CureEcho');
like(dies { $echo->image }, qr/\A坂上あゆみ has no image/, 'a girl with no image says so');

done_testing;
