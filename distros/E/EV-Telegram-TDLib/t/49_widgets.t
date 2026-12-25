use strict;
use warnings;
use Test::More;

BEGIN { $ENV{EV_TDLIB_SHUTDOWN_TIMEOUT} = 0.1 }

use EV;
use EV::Telegram::TDLib;
use Cpanel::JSON::XS;
use MIME::Base64 qw(encode_base64 decode_base64);

my @sent;
{
    no warnings 'redefine';
    *EV::Telegram::TDLib::_send = sub { push @sent, $_[1] };
}
sub last_req { Cpanel::JSON::XS->new->utf8->decode($sent[-1]) }
sub reply    { my ($c, $json) = @_; my $x = last_req()->{'@extra'};
               $c->inject_raw($json =~ s/\}\z/,"\@extra":"$x"}/r) }
sub refused  { my ($code, $re, $name) = @_; my $n = @sent;
               my $e = do { local $@; eval { $code->(); 1 } ? '' : $@ };
               like $e, $re, $name; is scalar(@sent), $n, "$name: nothing sent" }

my $td = EV::Telegram::TDLib->new(
    api_id => 1, api_hash => 'x', database_directory => 't/tmp-widgets');
my $big = '9007199254740993';   # 2^53 + 1, which a number cannot hold

# --- sending
{
    my @done;
    $td->send_widget(-100, "<b>\x{2713}</b>", width => 300, height => 200,
        public_data => '{"n":1}', chat_data => 'c', caption => '*hi*',
        parse_mode => 'markdown', caption_above => 1, allow_queries => 1,
        shared => 1, silent => 1, sub { push @done, [@_] });
    my $r = last_req();
    is $r->{'@type'}, 'sendMessage', 'send_widget goes out as a message';
    ok $r->{options}{disable_notification}, 'and takes the send_message options';
    my $w = $r->{input_message_content};
    is $w->{'@type'}, 'inputMessageWidget', 'with a widget as its content';
    is $w->{html}, "<b>\x{2713}</b>", 'the HTML survives as characters';
    is_deeply [@$w{qw(width height public_data chat_data)}], [300, 200, '{"n":1}', 'c'],
        'size and data are passed on';
    is $w->{caption}{text}, 'hi', 'the caption is parsed';
    is scalar(@{ $w->{caption}{entities} }), 1, 'and keeps its entity';
    ok $w->{$_}, "$_ is set"
        for qw(show_caption_above_media allow_queries is_shared);

    reply($td, '{"@type":"message","id":1048576,"chat_id":-100}');
    is scalar(@done), 0, 'the callback waits for delivery';
    $td->inject_raw('{"@type":"updateMessageSendSucceeded","old_message_id":1048576,'
                  . '"message":{"@type":"message","id":2,"chat_id":-100}}');
    is $done[0][0]{id}, 2, 'and gets the delivered message';

    $td->send_widget(-100, '<i>x</i>', sub {});
    $w = last_req()->{input_message_content};
    ok !$w->{$_}, "$_ is off unless asked for"
        for qw(show_caption_above_media allow_queries is_shared);
    refused sub { $td->send_widget(-100, '', sub {}) }, qr/needs some HTML/,
        'an empty widget';
    refused sub { $td->send_widget(-100, { html => 'x' }, sub {}) },
        qr/must be a string/, 'a widget given as a hashref';
}
{
    $td->send_shared_widget(-100, $big, chat_data => 'c', caption => 'hi', sub {});
    my $w = last_req()->{input_message_content};
    is $w->{'@type'}, 'inputMessageSharedWidget', 'send_shared_widget sends by id';
    like $sent[-1], qr/"widget_id":"$big"/, 'the int64 id crosses as a string';
    is $w->{chat_data}, 'c', 'with its chat data';
    is $w->{caption}{text}, 'hi', 'and its caption';
}

# --- editing: only what is given is marked as edited
{
    $td->edit_widget(-100, 5, public_data => 'p', sub {});
    my $r = last_req();
    is $r->{'@type'}, 'editMessageWidgetData', 'edit_widget sends its method';
    ok $r->{edit_public_data}, 'public data is edited';
    is $r->{public_data}, 'p', 'to the value given';
    ok !$r->{edit_chat_data}, 'and chat data is left alone';

    $td->edit_widget(-100, 5, chat_data => '', sub {});
    $r = last_req();
    ok $r->{edit_chat_data}, 'an empty string is still an edit';
    ok !$r->{edit_public_data}, 'and public data is left alone';
    refused sub { $td->edit_widget(-100, 5, sub {}) }, qr/public_data or chat_data/,
        'edit_widget with nothing to edit';

    $td->edit_inline_widget('abc', chat_data => 'c', sub {});
    $r = last_req();
    is $r->{'@type'}, 'editInlineMessageWidgetData', 'edit_inline_widget sends its method';
    is $r->{inline_message_id}, 'abc', 'for the inline message';
    refused sub { $td->edit_inline_widget('abc', sub {}) }, qr/public_data or chat_data/,
        'edit_inline_widget with nothing to edit';

    $td->edit_shared_widget($big, 'p', cache_time => 60, sub {});
    $r = last_req();
    is $r->{'@type'}, 'editWidgetData', 'edit_shared_widget sends its method';
    like $sent[-1], qr/"widget_id":"$big"/, 'the shared id crosses as a string';
    is $r->{cache_time}, 60, 'with its cache time';

    $td->edit_profile_widget('p', sub {});
    $r = last_req();
    is $r->{'@type'}, 'editBotProfileWidgetData', 'edit_profile_widget sends its method';
    is $r->{cache_time}, 0, 'keeping the cache time unless given';
    $td->edit_profile_widget_for(42, 'c', sub {});
    $r = last_req();
    is $r->{'@type'}, 'editBotProfileWidgetChatData', 'edit_profile_widget_for sends its method';
    is $r->{user_id}, 42, 'for one user';
}

# --- queries: four updates, one handler
{
    my @q;
    $td->on_widget_query(sub { push @q, $_[0] });
    my $data = encode_base64("a\0\xff", '');
    my $type = '"query_type":{"@type":"widgetQueryTypeData","with_wallet":false}';
    $td->inject_raw(qq({"\@type":"updateNewWidgetQuery","id":"$big","sender_user_id":42,)
        . qq("chat_id":-100,"message_id":5,"chat_instance":"7","chat_type":"group",)
        . qq($type,"data":"$data","widget_id":"0"}));
    is $q[0]{id}, $big, 'the query id keeps its precision';
    is $q[0]{source}, 'message', 'a query from a message says so';
    is_deeply [@{ $q[0] }{qw(sender_user_id chat_id message_id chat_type)}],
        [42, -100, 5, 'group'], 'with where it came from';
    is $q[0]{type}, 'widgetQueryTypeData', 'and its type';
    is $q[0]{data}, "a\0\xff", 'the data arrives decoded';
    ok !exists $q[0]{widget_id}, 'a widget that is not shared has no widget_id';

    $td->inject_raw(qq({"\@type":"updateNewInlineWidgetQuery","id":"2","sender_user_id":42,)
        . qq("inline_message_id":"abc",$type,"data":"$data","widget_id":"$big"}));
    is $q[1]{source}, 'inline', 'a query from an inline message';
    is $q[1]{inline_message_id}, 'abc', 'names the inline message';
    is $q[1]{widget_id}, $big, 'and the shared widget';
    ok !exists $q[1]{chat_id}, 'and no chat';

    $td->inject_raw(qq({"\@type":"updateNewWidgetCopyQuery","id":"3","sender_user_id":42,)
        . qq($type,"data":"$data","widget_id":"9"}));
    is $q[2]{source}, 'copy', 'a query from a copy';
    $td->inject_raw(qq({"\@type":"updateNewBotProfileWidgetQuery","id":"4",)
        . qq("sender_user_id":42,"query_type":{"\@type":"widgetQueryTypeSentTransaction",)
        . qq("msg_hash":"h"},"data":""}));
    is $q[3]{source}, 'profile', 'a query from the profile widget';
    is $q[3]{data}, '', 'with empty data as an empty string';
    is $q[3]{query_type}{msg_hash}, 'h', 'and the rest of its type at hand';

    $td->on_widget_query(undef);
    $td->inject_raw(qq({"\@type":"updateNewWidgetCopyQuery","id":"5",$type,"data":"$data"}));
    is scalar(@q), 4, 'a removed handler is not called';

    my $c = EV::Telegram::TDLib->new(api_id => 1, api_hash => 'x',
        database_directory => 't/tmp-widgets2', on_widget_query => sub { push @q, 'ctor' });
    $c->inject_raw(qq({"\@type":"updateNewWidgetCopyQuery","id":"6",$type,"data":"$data"}));
    is $q[-1], 'ctor', 'on_widget_query works from the constructor';

    $td->answer_widget_query($big, "\x{2713}", sub {});
    my $r = last_req();
    is $r->{'@type'}, 'answerWidgetQuery', 'answer_widget_query sends its method';
    like $sent[-1], qr/"widget_query_id":"$big"/, 'the query id crosses as a string';
    is $r->{data}, "\x{2713}", 'with text data';
}

# --- the user side
{
    $td->query_widget(-100, 5, "a\0\xff", with_wallet => 1, sub {});
    my $r = last_req();
    is $r->{'@type'}, 'getWidgetQueryAnswer', 'query_widget sends its method';
    is decode_base64($r->{data}), "a\0\xff", 'the data is encoded for TDLib';
    is $r->{query_type}{'@type'}, 'widgetQueryTypeData', 'as a data query';
    ok $r->{query_type}{with_wallet}, 'with the wallet only when asked';
    refused sub { $td->query_widget(-100, 5, "\x{2713}", sub {}) },
        qr/bytes, not text/, 'text where bytes belong';
}

done_testing;
