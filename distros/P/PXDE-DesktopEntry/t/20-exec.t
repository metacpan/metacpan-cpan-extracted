use v5.36;
use utf8;
use Test::More;
use PXDE::DesktopEntry;
sub entry ($exec, $extra = '') {
    PXDE::DesktopEntry->new(text => "[Desktop Entry]\nType=Application\nName=Name with %f\nIcon=icon name\nExec=$exec\n$extra");
}
sub argv ($exec, %options) { [entry($exec)->argv(%options)] }
is_deeply(argv('app'), ['app'], 'bare executable');
is_deeply(argv('app "two words" "" after'), ['app','two words','','after'], 'whole quotes and explicit empty argument');
is_deeply(argv('app %% %c %i %k after'), ['app','%','Name with %f','--icon','icon name','','after'], 'single expansion, icon pair, unknown file location and trailing argument');
is_deeply(argv('app %F after', files => ['/tmp/one two','/tmp/three']), ['app','/tmp/one two','/tmp/three','after'], 'file list keeps argument boundaries');
is_deeply(argv('app %U after', urls => ['https://example.org/a?x=1&y=2','file:///tmp/a']), ['app','https://example.org/a?x=1&y=2','file:///tmp/a','after'], 'URL list unchanged');
is_deeply(argv('app %u after', files => ['/tmp/local file']), ['app','/tmp/local file','after'], 'URL code accepts local paths');
is_deeply(argv('app --file=%f after', files => ['/tmp/a b']), ['app','--file=/tmp/a b','after'], 'single code may be embedded');
for my $code (qw(f F u U)) {
    is_deeply(argv("app %$code after"), ['app','after'], "absent %$code removed without losing following argument");
}
is_deeply(argv('app pre%f after'), ['app','pre','after'], 'absent embedded single field removed');
is_deeply(argv('app %d %D %n %N %v %m tail'), ['app','tail'], 'deprecated codes removed');
is_deeply(argv('app old%darg'), ['app','oldarg'], 'embedded deprecated code removed');
is_deeply(argv('app "100%%"'), ['app','100%'], 'quoted literal percent');
is_deeply(argv('"/path with space/app" "a;b|c"'), ['/path with space/app','a;b|c'], 'quoted reserved characters');
# Desktop-file decoding happens before command quote decoding.
is_deeply(argv('app "a\\\\$b"'), ['app','a$b'], 'two backslashes before dollar');
is_deeply(argv('app "a\\\\`b"'), ['app','a`b'], 'escaped backtick');
is_deeply(argv('app "a\\\\"b"'), ['app','a"b'], 'escaped quote');
my $slashes = 'app "a' . ('\\' x 4) . 'b"';
is_deeply(argv($slashes), ['app','a\\b'], 'four file backslashes produce one literal backslash');
is_deeply(argv('app %F', files => ['日本語', '$HOME;touch /tmp/nope']), ['app','日本語','$HOME;touch /tmp/nope'], 'input data never tokenized or interpolated');
for my $bad ('', 'app %', 'app %z', 'app %1', 'app %F %u', 'app %f %f', 'app pre%F', 'app %Utail', 'app x%i',
    'app "%f"', 'app "%c"', 'app "unterminated', 'app a"b"', 'app "a"b', "app 'single'", 'app a;b', 'app $HOME',
    'app *.txt', 'app ~/file', 'app "a$b"', 'app "a`b"', '=bad arg', '"" arg', '%c arg', './relative arg', "app\targ", 'app nonasciié') {
    my $e = entry($bad);
    ok(!$e->valid, "reject malformed Exec: $bad");
    eval { $e->argv }; like($@, qr/Invalid desktop entry/, 'cannot execute invalid command');
}
for my $args (
    ['app %f', files => ['a','b']], ['app %u', urls => ['a','b']],
    ['app %F', urls => ['https://example.org']], ['app %U', files => ['a'], urls => ['b']],
    ['app %F', files => ["a\0b"]], ['app %F', files => 'bad'], ['app', typo => 1], ['app', name => 'cannot override'],
) {
    my ($exec, @options) = @$args;
    eval { entry($exec)->argv(@options) }; ok($@, 'bad invocation rejected');
}
my $noicon = PXDE::DesktopEntry->new(text => "[Desktop Entry]\nType=Application\nName=App\nExec=app %i after\n");
is_deeply([$noicon->argv], ['app','after'], 'missing icon emits no arguments');
done_testing;
