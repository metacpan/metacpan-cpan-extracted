#!/usr/bin/env perl

use strict;
use warnings;

use Test::More ('tests' => 16);

# This script is testing that all the tied hash access methods throw an exception when called
# from outside the object hierarchy and let the call proceed otherwise

{
	package THS;

	use fields::guarded (
		'field1' => ['get', 'set'],
		'field2' => ['get', 'set'],
		'field3' => ['get', 'set']
	);

	sub new {
		my ($class) = @_;

		my THS $self = fields::guarded::new($class);

		return $self;
	}

	sub checked_clear {
		my ($self) = @_;

		%{$self} = ();

		return;
	}

	sub checked_delete {
		my ($self, $field_name) = @_;

		return delete($self->{$field_name});
	}

	sub checked_exists {
		my ($self, $field_name) = @_;

		return exists($self->{$field_name});
	}

	sub get_entry {
		my ($self) = @_;

		return each(%{$self});
	}

	sub get_initialized_fields_count {
		my ($self) = @_;

		return scalar(%{$self});
	}
}

my $expected_error_regex = qr/Unallowed usage of an object ref as a hash ref/;

my $ths = THS->new();

# CLEAR

eval '$ths->checked_clear();';

is($@, '', 'no error when CLEAR is triggered from inside the object');

eval '%{$ths} = ();';

like($@, $expected_error_regex, 'fail when CLEAR is triggered from outside the object');

# DELETE

eval '$ths->checked_delete("field1");';

is($@, '', 'no error when DELETE is triggered from inside the object');

eval 'delete($ths->{"field1"});';

like($@, $expected_error_regex, 'fail when DELETE is triggered from outside the object');

# EXISTS

eval '$ths->checked_exists("field1");';

is($@, '', 'no error when EXISTS is triggered from inside the object');

eval 'exists($ths->{"field1"});';

like($@, $expected_error_regex, 'fail when EXISTS is triggered from outside the object');

# FETCH

eval '$ths->get_field1();';

is($@, '', 'no error when FETCH is triggered from inside the object');

eval '$ths->{"field1"};';

like($@, $expected_error_regex, 'fail when FETCH is triggered from outside the object');

# SCALAR

eval '$ths->get_initialized_fields_count();';

is($@, '', 'no error when SCALAR is triggered from inside the object');

eval 'scalar(%{$ths});';

like($@, $expected_error_regex, 'fail when SCALAR is triggered from outside the object');

# STORE

eval '$ths->set_field1("val4"); $ths->set_field2("val5"); $ths->set_field3("val6");';

is($@, '', 'no error when STORE is triggered from inside the object');

eval '$ths->{"field1"} = "val7";';

like($@, $expected_error_regex, 'fail when STORE is triggered from outside the object');

# FIRSTKEY

eval 'my @keys = keys(%{$ths});';

like($@, $expected_error_regex, 'fail when FIRSTKEY is triggered from outside the object');

eval '$ths->get_entry();';

is($@, '', 'no error when FIRSTKEY is triggered from inside the object');

# NEXTKEY

eval '$ths->get_entry();';

is($@, '', 'no error when NEXTKEY is triggered from inside the object');

eval 'my ($key, $value) = each(%{$ths});';

like($@, $expected_error_regex, 'fail when NEXTKEY is triggered from outside the object');
