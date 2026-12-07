use strict;
use warnings;
use Test::More;
use HTTP::Entity::Parser;
use HTTP::Entity::Parser::MultiPart;
use HTTP::Entity::Parser::UrlEncoded;

sub env_for {
    my ($body, $type, $chunked) = @_;
    open my $input, '<', \$body or die $!;
    my $env = {
        CONTENT_TYPE => $type || 'application/x-www-form-urlencoded',
        'psgi.input' => $input,
    };
    if ($chunked) {
        $env->{HTTP_TRANSFER_ENCODING} = 'chunked';
    } else {
        $env->{CONTENT_LENGTH} = length $body;
    }
    return $env;
}

sub multipart_body {
    my (@parts) = @_;
    return join('', map {
        "--B\r\nContent-Disposition: form-data; $_->[0]\r\n\r\n$_->[1]\r\n"
    } @parts) . "--B--\r\n";
}

sub parse_multipart {
    my ($body, $opts, $env) = @_;
    $env ||= env_for($body, 'multipart/form-data; boundary=B');
    my $parser = HTTP::Entity::Parser->new;
    $parser->register('multipart/form-data', 'HTTP::Entity::Parser::MultiPart', $opts);
    return $parser->parse($env);
}

my $parser = HTTP::Entity::Parser->new(max_body_size => 3, buffer_length => 2);
$parser->register('application/x-www-form-urlencoded', 'HTTP::Entity::Parser::UrlEncoded');
my ($params) = $parser->parse(env_for('a=b'));
is_deeply($params, ['a', 'b'], 'body at size limit is accepted');
eval { $parser->parse(env_for('a=bc')) };
like($@, qr/max_body_size/, 'content length over limit is rejected');

{
    package t::ReadMarker;
    sub read { die "body read started\n" }
}

my $env = env_for('', undef, 0);
$env->{'psgi.input'} = bless {}, 't::ReadMarker';
$env->{CONTENT_LENGTH} = 256 * 1024 * 1024;
eval { HTTP::Entity::Parser->new->parse($env) };
like($@, qr/body read started/, 'default body limit permits exactly 256 MiB');
$env->{CONTENT_LENGTH}++;
eval { HTTP::Entity::Parser->new->parse($env) };
like($@, qr/max_body_size/, 'default body limit is enforced before reading');
$env->{CONTENT_LENGTH} = 'invalid';
eval { $parser->parse($env) };
like($@, qr/Invalid Content-Length/, 'invalid content length is rejected');

($params) = $parser->parse(env_for("2\r\na=\r\n1\r\nb\r\n0\r\n\r\n", undef, 1));
is_deeply($params, ['a', 'b'], 'chunked body at limit is accepted across reads');
eval { $parser->parse(env_for("4\r\n", undef, 1)) };
like($@, qr/max_body_size/, 'oversized declared chunk is rejected before receiving it');
eval { $parser->parse(env_for("2\r\na=\r\n2\r\n", undef, 1)) };
like($@, qr/max_body_size/, 'chunked limit applies to the combined body');
eval { $parser->parse(env_for('1' . ('x' x 8192), undef, 1)) };
like($@, qr/Chunk header exceeds/, 'unbounded chunk header is rejected');
my $buffered = env_for("3\r\na=b\r\n0\r\n\r\n", undef, 1);
$buffered->{'psgix.input.buffered'} = 1;
($params) = $parser->parse($buffered);
is_deeply($params, ['a', 'b'], 'already buffered chunked input is accepted');

my $url = HTTP::Entity::Parser::UrlEncoded->new(undef, {
    max_body_size => 7, max_pairs => 2,
});
$url->add('a=1&');
$url->add('b=2');
($params) = $url->finalize;
is_deeply($params, ['a', '1', 'b', '2'], 'URL-encoded limits accept exact boundaries');
eval { $url->add(';') };
like($@, qr/max_body_size/, 'URL-encoded size is checked before appending');
$url = HTTP::Entity::Parser::UrlEncoded->new(undef, { max_pairs => 2 });
$url->add('a&');
eval { $url->add(';') };
like($@, qr/max_pairs/, 'both separators count across URL-encoded chunks');
$url = HTTP::Entity::Parser::UrlEncoded->new;
eval { $url->add('a' . ('&a' x 1000)) };
like($@, qr/max_pairs/, 'default URL-encoded pair limit is enforced');
$url = HTTP::Entity::Parser::UrlEncoded->new(undef, { max_pairs => 0 });
$url->add('');
eval { $url->add('a') };
like($@, qr/max_pairs/, 'zero pairs permits an empty body only');
{
    my $default_url = HTTP::Entity::Parser::UrlEncoded->new;
    my $megabyte = 'x' x (1024 * 1024);
    my $ok = eval { $default_url->add($megabyte) for 1 .. 256; 1 };
    ok($ok, 'default URL-encoded body limit permits exactly 256 MiB');
    eval { $default_url->add('x') };
    like($@, qr/max_body_size/, 'default URL-encoded body limit rejects 256 MiB plus one byte');
}

my $field = ['name="f"', 'abc'];
my $file = ['name="f"; filename="a.txt"', 'data'];
my $empty_file = ['name="f"; filename=""', 'ignored'];
my $body = multipart_body($field, $empty_file, $file);
my ($fields, $uploads) = parse_multipart($body, {
    max_parts => 3, max_files => 1, max_field_size => 3,
});
is_deeply($fields, ['f', 'abc'], 'empty filename is discarded rather than treated as a field');
is(scalar @$uploads, 2, 'file and part limits accept exact boundaries');

my $empty_env = env_for(multipart_body($empty_file), 'multipart/form-data; boundary=B');
parse_multipart('', undef, $empty_env);
ok(!exists $empty_env->{'http.entity.parser.multipart.tempdir'},
    'empty filename creates no temporary directory or file');

eval { parse_multipart($body, { max_parts => 2 }) };
like($@, qr/max_parts/, 'multipart part limit is enforced');
eval { parse_multipart(multipart_body($file, $file), { max_files => 1 }) };
like($@, qr/max_files/, 'multipart file limit is enforced');
eval { parse_multipart(multipart_body($field), { max_field_size => 2 }) };
like($@, qr/max_field_size/, 'multipart field limit is enforced');
my $split_field = HTTP::Entity::Parser::MultiPart->new(
    { CONTENT_TYPE => 'multipart/form-data; boundary=B' }, { max_field_size => 7 });
eval { $split_field->add($_) for split //, multipart_body(['name="f"', '0abcdefg']) };
like($@, qr/max_field_size/, 'field size counts a zero-valued chunk');
eval { parse_multipart(multipart_body(($empty_file) x 1001)) };
like($@, qr/max_parts/, 'default multipart part limit is enforced');
eval { parse_multipart(multipart_body(($file) x 101)) };
like($@, qr/max_files/, 'default multipart file limit is enforced');
my $large_field = 'x' x (5 * 1024 * 1024);
($fields) = parse_multipart(multipart_body(['name="f"', $large_field]));
is(length($fields->[1]), length($large_field), 'default field limit permits exactly 5 MiB');
eval { parse_multipart(multipart_body(['name="f"', $large_field . 'x'])) };
like($@, qr/max_field_size/, 'default multipart field size limit is enforced');

my $failed_env = env_for(multipart_body($file, $file), 'multipart/form-data; boundary=B');
eval { parse_multipart('', { max_files => 1 }, $failed_env) };
like($@, qr/max_files/, 'file limit failure is propagated');
is_deeply($failed_env->{'http.entity.parser.multipart.tempdir'}, [],
    'temporary directory is released on parser failure');

my $direct_env = { CONTENT_TYPE => 'multipart/form-data; boundary=B' };
my $direct = HTTP::Entity::Parser::MultiPart->new($direct_env, { max_files => 1 });
my $first_part = "--B\r\nContent-Disposition: form-data; name=\"f\"; filename=\"a\"\r\n\r\ndata\r\n";
$direct->add($first_part);
my $dir = "$direct_env->{'http.entity.parser.multipart.tempdir'}[0]";
ok(-d $dir, 'temporary directory exists during parsing');
eval { $direct->add("--B\r\nContent-Disposition: form-data; name=\"f\"; filename=\"b\"\r\n\r\n") };
like($@, qr/max_files/, 'direct parser propagates limit failure');
ok(!-e $dir, 'temporary files and directory are removed on failure');

my $file_chunk = multipart_body($file);
my $first_chunk = sprintf("%x\r\n%s\r\n", length($file_chunk), $file_chunk);
$failed_env = env_for($first_chunk . "1000\r\n", 'multipart/form-data; boundary=B', 1);
my $chunk_parser = HTTP::Entity::Parser->new(max_body_size => length($file_chunk));
$chunk_parser->register('multipart/form-data', 'HTTP::Entity::Parser::MultiPart');
eval { $chunk_parser->parse($failed_env) };
like($@, qr/max_body_size/, 'chunked limit failure is propagated after a file');
is_deeply($failed_env->{'http.entity.parser.multipart.tempdir'}, [],
    'temporary directory is released on outer parser failure');

for my $case (
    [sub { HTTP::Entity::Parser->new(max_body_size => -1) }, 'max_body_size'],
    [sub { HTTP::Entity::Parser::MultiPart->new({}, { max_parts => undef }) }, 'max_parts'],
    [sub { HTTP::Entity::Parser::UrlEncoded->new(undef, { max_pairs => 'x' }) }, 'max_pairs'],
) {
    eval { $case->[0]->() };
    like($@, qr/$case->[1]/, "invalid $case->[1] is rejected");
}

done_testing;
