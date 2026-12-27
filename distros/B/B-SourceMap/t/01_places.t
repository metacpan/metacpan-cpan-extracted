use v5.38;
use Test2::V0;
use lib 't/lib';
use Compiled qw(places_of operators_of write_module);
use B::SourceMap;

# Each code is one sub; the places are those of its operators, from the outside to the inside
sub places ($code, @expected) {
    my $context = context();
    is places_of($code), \@expected, $code =~ s/\n/\\n/gr;
    $context->release;
}

subtest 'infix operators' => sub {
    places 'sub { $_[0] == 1 }',            '== 1:12';
    places 'sub { $_[0] && $_[1] || $_[2] }', '|| 1:21', '&& 1:12';
    places 'sub { $_[0] - $_[1] - $_[2] }',  '- 1:20', '- 1:12';
    places 'sub { $_[0] . $_[1] }',          '. 1:12';
    places 'sub { my $n = shift || 1; $n }', '|| 1:20';
    places 'sub { my $n = shift // 1; $n }', '// 1:20';
    places 'sub { my $n = wantarray && $_[0]; $n }', '&& 1:24';
    places 'sub { $_[0] += 1; $_[1] ||= 2 }', '+= 1:12', '||= 1:24';
    places 'sub { $_[0] ? $_[1] : $_[2] }',  '? 1:12';
    places 'sub { (time) x$_[0] }',          'x 1:13';
    places 'sub { $_[0] x= $_[1] }',         'x= 1:12';
    places 'sub { $_[0] << 2 >> $_[1] }',    '>> 1:17', '<< 1:12';
    places 'sub { $_[0] <<= 2 }',            '<<= 1:12';
    places 'sub { $_[0] xor $_[1] }',        'xor 1:12';
    places 'sub { $_[0] ^^ $_[1] }',         '^^ 1:12' if $] >= 5.040;
    places 'sub { $_[0] ^^= $_[1] }',        '^^= 1:12' if $] >= 5.042;
    places 'use feature "isa"; sub { $_[0] isa Some::Class }', 'isa 1:31';
    places 'use feature "bitwise"; sub { $_[0] |. $_[1] }', '|. 1:35';
};

subtest 'the text is what is written, not what the op does' => sub {
    is operators_of('sub { return 1 if !$_[0]; 2 }'), [hash { field op => 'or'; field text => 'if'; etc }];
};

subtest 'conditions' => sub {
    places 'sub { if ($_[0] && $_[1]) { 1 } }',         'if 1:6', '&& 1:16';
    places 'sub { unless ($_[0]) { 1 } }',              'unless 1:6';
    places 'sub { if ($_[0]) { 1 } elsif ($_[1]) { 2 } else { 3 } }', 'if 1:6', 'elsif 1:23';
    places 'sub { return 1 if $_[0]; 2 }',              'if 1:15';
    places "sub { return\n  unless \$_[0]; 2 }",        'unless 2:2';
    places 'sub { if (wantarray) { 1 } }',              'if 1:6';
    places 'sub { if (${ $_[0] }{key}) { 1 } }',        'if 1:6';
    places 'sub { if (!eval { $_[0]->run; 1 }) { 1 } }', 'if 1:6';
};

subtest 'loops' => sub {
    places 'sub { while ($_[0] < 3) { $_[0]++ } }',        'while 1:6', '< 1:19';
    places 'sub { while (<STDIN>) { print 1 } }',          'while 1:6';
    places 'sub { my ($n, @list) = @_; defined($list[$n + 1] = shift) }', '+ 1:44';
    places 'sub { do { $_[0]++ } until ($_[0] > 3) }',     'until 1:21', '> 1:34';
    places 'sub { 1 while $_[0]->next }',                  'while 1:8';
    places 'sub { for (my $i = 0; $i < 3; $i++) { 1 } }',  'for 1:6', '< 1:25';
    places 'sub { for my $n (@_) { return 1 if $n } }',    'if 1:32';
};

subtest 'what comes near the operators' => sub {
    places 'sub { ($_[0] || $_[1]) && sub { $_[0] && 1 } }', '&& 1:38', '&& 1:23', '|| 1:13';
    places 'sub { $_[0] & &main::name }',             '& 1:12';
    places "sub { \$_[0] # && ||\n  && \$_[1] }",     '&& 2:2';
    places 'sub { "$_[0] && " && $_[1] }',            '&& 1:18', 'concat: in a quote';
    places "sub { if (\$_[0] =~ / ^\n \\d+ /x) { 1 } }", 'if 1:6';
    places "sub { join('', <<A) . \$_[0] }\n&& ||\nA\n;sub { \$_[0] || 1 }", '. 1:20', '|| 4:13';
    places 'sub { $_[0] || !0 && !1 }',               '|| 1:12';
    places "sub { (\$_[0] or #\n1) && \$_[1] }",      '&& 2:3', 'or 1:13';
    places "sub {\n  # more\n  1 while \$_[0]->next }", 'while 3:4';
};

subtest 'what is not in the source' => sub {
    places 'sub { return 60 * 5 }';
    places 'sub { "$_[0] and" }',        'concat: in a quote';
    places 'sub { $_[0] =~ s/a/$_[1] + 1/e }', 'add: in a quote';
    places 'eval q{sub { $_[0] && 1 }}';
    places qq{# line 7\nsub { \$_[0] && 1 }}, 'and: other text';
};

subtest 'the caller reads files its own way' => sub {
    local $/;
    places "\n\nsub { \$_[0] && 1 }", '&& 3:12';
};

subtest 'ways to load a file' => sub {
    my $path  = write_module('sub { $_[0] && 1 }');
    my $outer = write_module("do '$path'; delete \$INC{'$path'}; eval q{require '$path'}; sub { \$_[0] || 1 }");
    my sub texts ($wanted, $code) { return [map { $_->{text} } B::SourceMap->record($wanted, $code)->@*] }

    is texts($path, sub { do $path }), ['&&'], 'do';
    is texts([$path, $outer], sub { do $_ for $outer, $path }), ['||', '&&', '&&', '&&'], 'several files, the whole of the first before what it loads';
    is texts([], sub { do $path }), [], 'no file';

    my ($directory, $name) = $path =~ m{\A(.+)/(.+)\z};
    is texts($name, sub { do $path }), ['&&'], 'the end of the path';
    is texts(substr($name, 1), sub { do $path }), [], 'not a part of a name';

    my $object = bless { path => $path }, 'Some::Path';
    { package Some::Path; use overload '""' => sub ($self, @) { $self->{path} } }
    is texts($object, sub { do $path }), ['&&'], 'an object that is a path';

    B::SourceMap->start($name);
    do $path;
    is [map { $_->{text} } B::SourceMap->stop->@*], ['&&'], 'start and stop';
    like dies { B::SourceMap->stop }, qr/not recording/, 'stop without start';
    is texts($path, sub { do $outer }), ['&&', '&&'], 'from another file, by do and by require in a string eval';
};

done_testing;
