#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Picture::Lock ();

# What a program may import, and what it may not. The six that work on a
# directory are called on the class: lock is the name of one of perl's own
# functions, and is never put in anyone's way.

my @password = qw(picture generate_password validate_password needs_rehash rehash_password dummy_validate);
my @parts    = qw(compress decompress);
my @moved    = qw(blake2b argon2id seal open_sealed);
my @methods  = qw(lock unlock verify list rekey info);

{
    no warnings 'once';
    is_deeply([ sort @Picture::Lock::EXPORT_OK ], [ sort @password, @parts ], 'the eight functions can be imported, and nothing else');
    is_deeply(\@Picture::Lock::EXPORT, [], 'nothing is imported unless it is asked for');
    is_deeply($Picture::Lock::EXPORT_TAGS{password}, \@password, ':password is the six of a picture as a password');
    is_deeply($Picture::Lock::EXPORT_TAGS{parts}, \@parts, ':parts is the two that pack and unpack');
    is_deeply($Picture::Lock::EXPORT_TAGS{all}, [ @password, @parts ], ':all is both');
    is(join(' ', sort keys %Picture::Lock::EXPORT_TAGS), 'all parts password', 'and those are the tags there are');
}
is_deeply([ grep { !defined &{"Picture::Lock::$_"} } @password, @parts ], [], 'every name that can be imported is a function that is there');

sub has { my ($package) = @_; return join ' ', grep { $package->can($_) } @password, @parts, @methods }

{ package Asked::Nothing; use Picture::Lock; }
{ package Asked::Two; use Picture::Lock qw(generate_password validate_password); }
{ package Asked::Password; use Picture::Lock qw(:password); }
{ package Asked::Parts; use Picture::Lock qw(:parts); }
{ package Asked::All; use Picture::Lock qw(:all); }
{ package Asked::Less; use Picture::Lock qw(:parts !compress); }

is(has('Asked::Nothing'), '', 'a bare use imports nothing');
is(has('Asked::Two'), 'generate_password validate_password', 'two names asked for are the two imported');
is(has('Asked::Password'), "@password", ':password imports its six');
is(has('Asked::Parts'), "@parts", ':parts imports its two');
is(has('Asked::All'), "@password @parts", ':all imports the eight, and none of the six that are called on the class');
is(has('Asked::Less'), 'decompress', 'a name can be left out of a tag');
is_deeply([ grep { \&{"Asked::All::$_"} != \&{"Picture::Lock::$_"} } @password, @parts ], [], 'what is imported is the function itself');

{
    package Asked::Calls;
    use Picture::Lock qw(picture compress decompress);
    ::is_deeply({ picture(image_bytes => 'not a picture') }, { Picture::Lock::picture(image_bytes => 'not a picture') }, 'an imported function answers as it does by its full name');
    ::is(decompress(compress('abcd' x 100), 400), 'abcd' x 100, 'and two of them together');
}

for my $name (@methods, @moved, '_random', 'nope') {
    my $fine = eval "package Asked::Refused; use Picture::Lock qw($name); 1";
    ok(!$fine && $@ =~ /"\Q$name\E" is not exported by the Picture::Lock module/, "$name is not exported, and asking for it says so");
}
is(has('Asked::Refused'), '', 'and nothing was imported by any of those');
is_deeply([ grep { !Picture::Lock->can($_) } @methods ], [], 'the six that work on a directory are there to be called on the class');

{
    # In a package that imports everything, lock is still perl's own.
    package Asked::Own;
    use Picture::Lock qw(:all);
    my %shared;
    ::ok(eval { lock(%shared); 1 }, 'lock, in a package that imports all there is, is perl\'s own lock');
}

done_testing;
