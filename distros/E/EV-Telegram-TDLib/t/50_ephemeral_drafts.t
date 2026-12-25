use strict;
use warnings;
use Test::More;

BEGIN { $ENV{EV_TDLIB_SHUTDOWN_TIMEOUT} = 0.1 }

use EV;
use EV::Telegram::TDLib;
use Cpanel::JSON::XS;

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
    api_id => 1, api_hash => 'x', database_directory => 't/tmp-ephemeral');
my $big  = '9007199254740993';
my $keys = { '@type' => 'replyMarkupInlineKeyboard', rows => [] };

# --- sending: TDLib answers with a temporary message and confirms later
{
    my @done;
    $td->send_ephemeral(-100, 42, '*hi*', parse_mode => 'markdown', reply_to => 5,
        topic => 3, protect_content => 1, reply_markup => $keys,
        callback_query_id => $big, replace => 1, sub { push @done, [@_] });
    my $r = last_req();
    is $r->{'@type'}, 'sendEphemeralMessage', 'send_ephemeral sends its method';
    is_deeply [@$r{qw(chat_id receiver_user_id)}], [-100, 42], 'to one user in the chat';
    is $r->{input_message_content}{text}{text}, 'hi', 'text is formatted as send_message does';
    is $r->{reply_to}{message_id}, 5, 'reply_to';
    is $r->{topic_id}{forum_topic_id}, 3, 'topic';
    ok $r->{protect_content}, 'protect_content';
    is $r->{reply_markup}{'@type'}, 'replyMarkupInlineKeyboard', 'reply_markup';
    like $sent[-1], qr/"callback_query_id":"$big"/, 'the query id crosses as a string';
    ok $r->{replace_callback_query_message}, 'replace';

    reply($td, '{"@type":"message","id":1048576,"chat_id":-100}');
    is scalar(@done), 0, 'the callback waits for delivery';
    $td->inject_raw('{"@type":"updateMessageSendSucceeded","old_message_id":1048576,'
        . '"message":{"@type":"message","id":2,"chat_id":-100,"ephemeral_message_id":9}}');
    is $done[0][0]{ephemeral_message_id}, 9, 'and gets the id that editing needs';

    $td->send_ephemeral(-100, 42, 'x', sub { push @done, [@_] });
    reply($td, '{"@type":"message","id":1048577,"chat_id":-100}');
    $td->inject_raw('{"@type":"updateMessageSendFailed","old_message_id":1048577,'
        . '"message":{"@type":"message","id":3,"chat_id":-100},'
        . '"error":{"@type":"error","code":400,"message":"NO"}}');
    is $done[1][1]{message}, 'NO', 'a failed delivery is an error';

    $td->send_ephemeral(-100, 42, 'x', wait => 'accepted', sub { push @done, [@_] });
    reply($td, '{"@type":"message","id":1048578,"chat_id":-100}');
    is $done[2][0]{id}, 1048578, "wait => 'accepted' answers at once";

    refused sub { $td->send_ephemeral(-100, 42, 'x', wait => 'soon', sub {}) },
        qr/unknown wait mode/, 'a mistyped wait mode';
    refused sub { $td->send_ephemeral(-100, 42, 'x', $_ => 1, sub {}) },
        qr/send_ephemeral cannot be $_/, "$_ on an ephemeral message"
        for qw(silent schedule);
}

# --- content: text, a file, or a prebuilt inputMessage*
{
    $td->send_ephemeral(-100, 42,
        { file => 'p.jpg', kind => 'photo', caption => 'c', width => 10 }, sub {});
    my $c = last_req()->{input_message_content};
    is $c->{'@type'}, 'inputMessagePhoto', 'a file is sent as its kind';
    is $c->{photo}{photo}{path}, 'p.jpg', 'from its path';
    is $c->{photo}{width}, 10, 'with its metadata';
    is $c->{caption}{text}, 'c', 'and caption';
    $td->send_ephemeral(-100, 42, { '@type' => 'inputMessageLocation' }, sub {});
    is last_req()->{input_message_content}{'@type'}, 'inputMessageLocation',
        'a prebuilt content passes through';
    refused sub { $td->send_ephemeral(-100, 42, { path => 'p.jpg' }, sub {}) },
        qr/text, a \{ file => \.\.\. \} hashref or an inputMessage/, 'a hashref that is neither';
    refused sub { $td->send_ephemeral(-100, 42, { '@type' => 'inputFileLocal' }, sub {}) },
        qr/text, a \{ file => \.\.\. \} hashref or an inputMessage/, 'some other TL object';
}

# --- answering a button press
{
    my @done;
    $td->reply_ephemeral($big, 'done', replace => 1, protect_content => 1,
        reply_markup => $keys, sub { push @done, [@_] });
    my $r = last_req();
    is $r->{'@type'}, 'replyToCallbackQueryWithEphemeralMessage', 'reply_ephemeral sends its method';
    like $sent[-1], qr/"callback_query_id":"$big"/, 'the query id crosses as a string';
    ok $r->{replace_callback_query_message}, 'replace';
    ok $r->{protect_content}, 'protect_content';
    is $r->{input_message_content}{text}{text}, 'done', 'with the text';
    reply($td, '{"@type":"message","id":7,"chat_id":-100}');
    is $done[0][0]{id}, 7, 'and TDLib answers with the sent message, so nothing is awaited';
}

# --- editing and deleting
{
    $td->edit_ephemeral(-100, 42, 9, 'new', reply_markup => $keys, sub {});
    my $r = last_req();
    is $r->{'@type'}, 'editEphemeralMessage', 'edit_ephemeral sends its method';
    is_deeply [@$r{qw(chat_id receiver_user_id ephemeral_message_id)}], [-100, 42, 9],
        'for the message by its three ids';
    is $r->{input_message_content}{text}{text}, 'new', 'with the new text';
    $td->edit_ephemeral(-100, 42, 9, undef, reply_markup => $keys, sub {});
    is last_req()->{input_message_content}, undef, 'undef edits only the keyboard';
    refused sub { $td->edit_ephemeral(-100, 42, 9, undef, sub {}) },
        qr/needs new content or a reply_markup/, 'an edit of nothing';

    $td->edit_ephemeral_caption(-100, 42, 9, 'cap', caption_above => 1, sub {});
    $r = last_req();
    is $r->{'@type'}, 'editEphemeralMessageCaption', 'edit_ephemeral_caption sends its method';
    is $r->{caption}{text}, 'cap', 'with the caption';
    ok $r->{show_caption_above_media}, 'above the media';

    $td->delete_ephemeral(-100, 42, 9, sub {});
    is last_req()->{'@type'}, 'deleteEphemeralMessage', 'delete_ephemeral sends its method';
}

# --- streamed drafts
{
    $td->send_draft(42, $big, '*hi*', parse_mode => 'markdown', topic => 3,
        can_stop => 1, keep_on_stop => 1, sub {});
    my $r = last_req();
    is $r->{'@type'}, 'sendTextMessageDraft', 'send_draft sends its method';
    like $sent[-1], qr/"draft_id":"$big"/, 'the draft id crosses as a string';
    is $r->{forum_topic_id}, 3, 'topic';
    ok $r->{can_stop} && $r->{keep_on_stop}, 'the stop button';
    is $r->{text}{text}, 'hi', 'the text so far';
    $td->send_draft(42, 1, undef, sub {});
    ok !defined last_req()->{text}, 'undef shows the placeholder';
    refused sub { $td->send_draft(42, 0, 'x', sub {}) }, qr/draft_id must not be 0/,
        'a zero draft id';

    my @stop;
    $td->on_draft_stopped(sub { push @stop, [@_] });
    $td->inject_raw(qq({"\@type":"updateStopMessageDraft","chat_id":42,)
                  . qq("forum_topic_id":0,"draft_id":"$big"}));
    is_deeply $stop[0], [42, $big, undef], 'on_draft_stopped gets the chat and draft';
    $td->inject_raw(q({"@type":"updateStopMessageDraft","chat_id":42,)
                  . q("forum_topic_id":3,"draft_id":"1"}));
    is $stop[1][2], 3, 'and the topic when there is one';

    $td->stop_draft(42, $big, topic => 3, sub {});
    $r = last_req();
    is $r->{'@type'}, 'stopPendingMessage', 'stop_draft is the button on the user side';
    like $sent[-1], qr/"draft_id":"$big"/, 'with the draft id as a string';
    is $r->{topic_id}{forum_topic_id}, 3, 'and the topic';
}

done_testing;
