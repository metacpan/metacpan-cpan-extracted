use v5.36;
use Test::More;
use PXDE::Service::Protocol qw(encode_message decode_message valid_request result error_result MAX_FRAME);
my $req = { v => 1, type => 'request', id => 1, method => 'ping', args => [] };
ok valid_request($req), 'valid request';
is_deeply decode_message(encode_message($req)), $req, 'round trip';
my $unicode = { text => "snowman \x{2603}" };
is_deeply decode_message(encode_message($unicode)), $unicode, 'UTF-8 round trip';
for my $bad ('', 'null', '[]', '{', 'true', '"' . ('a' x MAX_FRAME) . '"',
    ('{"a":' x 40) . 'null' . ('}' x 40)) {
    ok !eval { decode_message($bad); 1 }, 'bad payload rejected';
}
for my $patch ({v=>2}, {type=>'event'}, {id=>0}, {id=>-1}, {id=>2147483648},
    {id=>[]}, {method=>'DESTROY'}, {method=>'.ping'}, {method=>{}},
    {args=>{}}, {args=>[(0)x65]}, {extra=>1}) {
    ok !valid_request({%$req,%$patch}), 'bad request rejected';
}
ok !valid_request({}), 'missing fields';
ok !eval { encode_message([]); 1 }, 'non-object output';
ok !eval { encode_message({x=>'x' x MAX_FRAME}); 1 }, 'oversize output';
is_deeply result(1,'yes'), {v=>1,type=>'result',id=>1,status=>'ok',value=>'yes'}, 'reply';
is error_result(2,'bad','no')->{id}, 2, 'error ID';
done_testing;
