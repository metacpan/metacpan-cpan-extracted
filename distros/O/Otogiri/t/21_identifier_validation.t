#!/usr/bin/env perl

use strict;
use warnings;
use Test::More;
use Test::Exception;
use Otogiri;

my $db = Otogiri->new(connect_info => ['dbi:SQLite::memory:', '', '']);

$db->do(q{
    CREATE TABLE member (
        id INTEGER PRIMARY KEY,
        name TEXT
    )
});

subtest 'malicious table name is rejected' => sub {
    my $evil_table = q{member" ; DROP TABLE member; --};
    throws_ok { $db->select($evil_table => {id => 1}) } qr/Invalid identifier/, 'select';
    throws_ok { $db->single($evil_table => {id => 1}) } qr/Invalid identifier/, 'single';
    throws_ok { $db->insert($evil_table => {name => 'x'}) } qr/Invalid identifier/, 'insert';
    throws_ok { $db->update($evil_table => {name => 'x'}, {id => 1}) } qr/Invalid identifier/, 'update';
    throws_ok { $db->delete($evil_table => {id => 1}) } qr/Invalid identifier/, 'delete';
};

subtest 'malicious column name is rejected' => sub {
    my $evil_col = q{name" ; DROP TABLE member; --};
    throws_ok { $db->select(member => {$evil_col => 1}) } qr/Invalid identifier/, 'select condition key';
    throws_ok { $db->insert(member => {$evil_col => 'x'}) } qr/Invalid identifier/, 'insert column key';
    throws_ok { $db->update(member => {$evil_col => 'x'}, {id => 1}) } qr/Invalid identifier/, 'update set key';
    throws_ok { $db->update(member => {name => 'x'}, {$evil_col => 1}) } qr/Invalid identifier/, 'update where key';
    throws_ok { $db->delete(member => {$evil_col => 1}) } qr/Invalid identifier/, 'delete condition key';
};

subtest 'normal usage still works' => sub {
    lives_ok { $db->insert(member => {name => 'oreore'}) } 'insert';
    lives_ok { $db->update(member => {name => 'tonkichi'}, {name => 'oreore'}) } 'update';
    my $row;
    lives_ok { $row = $db->single(member => {name => 'tonkichi'}) } 'single';
    is $row->{name}, 'tonkichi';
    lives_ok { $db->delete(member => {name => 'tonkichi'}) } 'delete';
};

done_testing;
