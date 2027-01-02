#!/usr/bin/perl
use v5.20;
use utf8;

$|++;

=encoding utf8

=pod

This shows what happens when you use a redactable string by accident,
and how to get the actual string when you need it.

=cut

use String::Redactable;


{
use warnings qw(String::Redactable);

my $secret = 'A_12345';
my $redactable = String::Redactable->new($secret);
say "The secret is " . $redactable->to_str_unsafe;

say "The password is $redactable"; # warning here
say "The secret is " . $redactable->to_str_unsafe;

no warnings qw(String::Redactable);
say "The password is $redactable";
say "The secret is " . $redactable->to_str_unsafe;
}

{
no warnings qw(String::Redactable);

my $secret = 'B_12345';

my $redactable = String::Redactable->new($secret);
say "The secret is " . $redactable->to_str_unsafe;

say "The password is $redactable";
say "The secret is " . $redactable->to_str_unsafe;

say "The password is $redactable";
}


=head1 Part 2: Tie

=cut

use Tie::String::Redactable;

{
use warnings qw(String::Redactable);

my $secret = 'C_12345';
my $object = tie my $string, 'Tie::String::Redactable', $secret;

say "The password is $string"; # warning here
say "The secret is " . $object->to_str_unsafe;

$string = 'new value'; # ignored, with a warning
say "The secret is " . $object->to_str_unsafe;

no warnings qw(String::Redactable);
say "The password is $string";
say "The secret is " . (tied $string)->to_str_unsafe;
}
