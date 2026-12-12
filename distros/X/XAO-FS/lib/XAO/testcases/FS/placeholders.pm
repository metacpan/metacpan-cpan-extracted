package XAO::testcases::FS::placeholders;
use strict;
use XAO::Utils;
use Error qw(:try);

use base qw(XAO::testcases::FS::base);
# If we have /Customers/Orders and /Orders and then drop_placeholder on
# /Customers it also drops /Orders from _MEMORY_, not from the
# database. Should not do that!
#
# AM: 2003-10-09
#
sub test_double_drop_20031009 {
    my $self=shift;
    my $odb=$self->get_odb();

    my $root=$odb->fetch('/');
    $root->add_placeholder(
        name        => 'Orders',
        type        => 'list',
        class       => 'Data::Order',
        key         => 'order_id',
    );

    $self->assert($root->exists('Orders'),
                  "Orders was not created");

    my $c1=$root->get('Customers')->get('c1');
    $c1->add_placeholder(
        name        => 'Orders',
        type        => 'list',
        class       => 'Data::Product',
        key         => 'order_id',
    );

    $self->assert($c1->exists('Orders'),
                  "c1/Orders was not created");

    $root->drop_placeholder('Customers');

    $self->assert(!$root->exists('Customers'),
                  "Customers exists after drop_placeholder (1)");
    $self->assert($root->exists('Orders'),
                  "Orders does not exist, but should");

    $root->add_placeholder(
        name        => 'Customers',
        type        => 'list',
        class       => 'Data::Customer',
        key         => 'order_id',
    );

    $self->assert($root->exists('Customers'),
                  "Customers was not created");

    $root->drop_placeholder('Customers');

    $self->assert(!$root->exists('Customers'),
                  "Customers exists after drop_placeholder (2)");
    $self->assert($root->exists('Orders'),
                  "Orders does not exist, but should");

    $root->drop_placeholder('Orders');

    $self->assert(!$root->exists('Customers'),
                  "Customers exists after drop_placeholder (3)");
    $self->assert(!$root->exists('Orders'),
                  "Orders exists after drop_placeholder");
}

###############################################################################

sub test_key_charset {
    my $self=shift;

    my $odb=$self->get_odb();

    my $customer=$odb->fetch('/Customers/c1');
    $self->assert(ref($customer),
                  "Can't fetch /Customers/c1");

    $customer->add_placeholder(
        name        => 'Orders',
        type        => 'list',
        class       => 'Data::Order',
        key         => 'order_id',
    );

    my $orders=$customer->get('Orders');
    my $no=$orders->get_new;

    my $cs=$no->describe('order_id')->{'key_charset'};
    $self->assert($cs eq 'binary',
                  "Got wrong key_charset, method 1, expected 'binary', got '$cs'");

    $cs=$orders->key_charset;
    $self->assert($cs eq 'binary',
                  "Got wrong key_charset, method 2, expected 'binary', got '$cs'");

    $no->add_placeholder(
        name        => 'name',
        type        => 'text',
        maxlength   => 10,
    );

    my $k1='ABCdef';
    my $k2='abcDEF';

    $no->put(name => 'k1');
    $orders->put($k1 => $no);

    $no->put(name => 'k2');
    $orders->put($k2 => $no);

    my $v1=$orders->get($k1)->get('name');
    my $v2=$orders->get($k2)->get('name');

    $self->assert($v1 eq 'k1',
                  "Expected 'k1', got '$v1', key_charset 'binary'");
    $self->assert($v2 eq 'k2',
                  "Expected 'k2', got '$v2', key_charset 'binary'");

    $customer->drop_placeholder('Orders');

    ##
    # Now checking on latin1 key_charset, it should be case insensitive
    #
    $customer->add_placeholder(
        name        => 'Orders',
        type        => 'list',
        class       => 'Data::Order',
        key         => 'order_id',
        key_charset => 'latin1',
    );

    $orders=$customer->get('Orders');
    $no=$orders->get_new;

    $cs=$no->describe('order_id')->{'key_charset'};
    $self->assert($cs eq 'latin1',
                  "Got wrong key_charset, method 1, expected 'latin1', got '$cs'");

    $cs=$orders->key_charset;
    $self->assert($cs eq 'latin1',
                  "Got wrong key_charset, method 2, expected 'latin1', got '$cs'");

    $no->add_placeholder(
        name        => 'name',
        type        => 'text',
        maxlength   => 10,
    );

    my $k='abcdeFGHIK';
    $no->put(name => 'zzzzzz');
    $orders->put($k => $no);

    for($k,lc($k),uc($k)) {
        $self->assert($orders->exists($_),
                      "Expected '$_' to exist, key_charset 'latin1'");
    }
}

###############################################################################

sub test_key_length {
    my $self=shift;

    my $odb=$self->get_odb();

    my $customer=$odb->fetch('/Customers/c1');
    $self->assert(ref($customer),
                  "Can't fetch /Customers/c1");

    $customer->add_placeholder(
        name        => 'Orders',
        type        => 'list',
        class       => 'Data::Order',
        key         => 'order_id',
        key_length  => 40,
    );

    my $orders=$customer->get('Orders');
    my $no=$orders->get_new;

    my $kl=$no->describe('order_id')->{'key_length'};
    $self->assert($kl == 40,
                  "Got wrong key length, method 1");

    $kl=$orders->key_length;
    $self->assert($kl == 40,
                  "Got wrong key length, method 2");

    $no->add_placeholder(
        name        => 'name',
        type        => 'text',
        maxlength   => 10,
    );

    my $k1=('Z' x 35) . '11';
    my $k2=('Z' x 35) . '22';

    $no->put(name => 'k1');
    $orders->put($k1 => $no);

    $no->put(name => 'k2');
    $orders->put($k2 => $no);

    my $v1=$orders->get($k1)->get('name');
    my $v2=$orders->get($k2)->get('name');

    $self->assert($v1 eq 'k1',
                  "Expected 'k1', got '$v1'");
    $self->assert($v2 eq 'k2',
                  "Expected 'k2', got '$v2'");
}

###############################################################################

sub test_same_field_name {
    my $self=shift;

    my $odb=$self->get_odb();

    my $customer=$odb->fetch('/Customers/c1');
    $self->assert(ref($customer),
                  "Can't fetch /Customers/c1");

    $customer->add_placeholder(name => 'first_name',
                               type => 'text',
                               maxlength => 20);

    my $thrown=1;
    try {
        $customer->add_placeholder(name => 'first_name',
                                   type => 'text',
                                   maxlength => 20);
    } otherwise {
        $thrown=1;
    };

    $self->assert($thrown,
                  "Succeeded in adding new placeholder with already used name!");

    $customer->drop_placeholder('first_name');
}

###############################################################################

sub test_data_placeholder {
    my $self=shift;

    my $odb=$self->get_odb();

    my $customer=$odb->fetch('/Customers/c1');
    $self->assert(ref($customer),
                  "Can't fetch /Customers/c1");

    $customer->add_placeholder(name => 'first_name',
                               type => 'text',
                               maxlength => 20);

    my $name='John Doe';
    $customer->put(first_name => $name);
    my $got=$customer->get('first_name');
    $self->assert($name eq $got,
                  "Got ($got) not what was stored ($name)");

    $customer->drop_placeholder('first_name');
}

###############################################################################

sub test_list_placeholder {
    my $self=shift;

    my $odb=$self->get_odb();

    my $customer=$odb->fetch('/Customers/c1');
    $self->assert(ref($customer),
                  "Can't fetch /Customers/c1");

    $customer->add_placeholder(name   => 'Orders',
                               type   => 'list',
                               class  => 'Data::Order',
                               key    => 'order_id');

    my $cust_orders=$customer->get('Orders');
    $self->assert(ref($cust_orders),
                  "Can't get reference to Orders list from /Customers/c1");

    my $o1=$odb->new(objname => 'Data::Order');
    $self->assert(ref($o1),
                  "Can't create an empty order");

    $o1->add_placeholder(name => 'foo', type => 'text', maxlength => 50);
    $o1->put(foo => 'bar');

    $cust_orders->put(o0 => $o1);
    $cust_orders->put(o1 => $o1);
    $cust_orders->put(o2 => $o1);
    my $order=$odb->fetch('/Customers/c1/Orders/o1');
    $self->assert(ref($order),
                  "Can't save order into /Customers/c1");
    my $got=$order->get('foo');
    $self->assert($got eq 'bar',
                  "Got wrong value in the order ($got!='bar')");

    my @k=sort $cust_orders->keys;
    $self->assert($k[2] eq 'o2',
                  "Got wrong key in the key list (".join(',',@k).")");

    $order->put(foo => 'new');
    $got=$odb->fetch('/Customers/c1/Orders/o1/foo');
    $self->assert($got eq 'new',
                  "Got wrong value in the order ($got!='new')");

    # Checking how automatic naming works
    #
    my $c2orders=$odb->fetch('/Customers/c2/Orders');
    $self->assert(ref($c2orders),
                  "Can't fetch /Customers/c2/Orders");

    $o1->put(foo => 'under c2');
    my $newname=$c2orders->put($o1);
    $got=$odb->fetch("/Customers/c2/Orders/$newname/foo");
    $self->assert($got eq 'under c2',
                  "Got wrong value in the order ($got!='under c2')");

    # Adding third level placeholder on Order.
    #
    $order->add_placeholder(name   => 'Products',
                            type   => 'list',
                            class  => 'Data::Product',
                            key    => 'product_id');
    my $products=$order->get('Products');
    $self->assert(ref($products),
                  "Can't get reference to Products list from /Customers/c1/Orders/o1");
    my $product=$products->get_new();
    $product->add_placeholder(name => 'name',
                              type => 'text',
                              maxlength => 50);
    $product->put(name => 'test');
    my $newprod=$products->put($product);
    $product=$products->get($newprod);
    $self->assert(ref($product),
                  "Can't put test product into Products");
    $got=$product->get('name');
    $self->assert($got eq 'test',
                  "Got not what was stored into product ($got!='test')");

    ##
    # Deleting
    #
    $cust_orders->delete('o1');
    my $thrown=0;
    try {
        $cust_orders->get('o1');
    } otherwise {
        $thrown=1;
    };
    $self->assert($thrown,
                  "Can still retrieve deleted Order");
    $c2orders->delete($newname);
    $thrown=0;
    try {
        $c2orders->get($newname);
    } otherwise {
        $thrown=1;
    };
    $self->assert($thrown,
                  "Deleted order c2/$newname is still there");

    ##
    # Deleting lists
    #
    $customer->drop_placeholder('Orders');
    $got=1;
    try {
        $order=$customer->get('Orders');
    } otherwise {
        $got=0;
    };
    $self->assert(!$got,
                  "Still can retrieve Orders after dropping placeholder");
}

###############################################################################

# Checking that it is impossible to create more then one list for the
# same class.

###############################################################################

# Unique indexes on connected tables must be built on the actual
# connector field, not on a hard-coded 'parent_unique_id'.
#
sub test_unique_custom_connector {
    my $self=shift;

    my $odb=$self->get_odb();

    my $c1=$odb->fetch('/Customers/c1');

    $c1->add_placeholder(
        name        => 'Orders',
        type        => 'list',
        class       => 'Data::Order',
        key         => 'order_id',
        connector   => 'cust_uid',
    );

    my $order=$c1->get('Orders')->get_new;

    my %fields=(
        uint    => { type => 'integer', minvalue => 0, unique => 1 },
        ureal   => { type => 'real', unique => 1 },
        utext   => { type => 'text', maxlength => 20, unique => 1 },
        itext   => { type => 'text', maxlength => 20, index => 1 },
    );

    foreach my $name (sort keys %fields) {
        $order->add_placeholder(name => $name, %{$fields{$name}});
    }

    my $table=$order->_class_description->{'table'};
    my $indexes=$self->get_table_indexes($table);

    foreach my $name (qw(uint ureal utext)) {
        my $idata=$indexes->{"fsu__${name}_"};
        $self->assert($idata && $idata->{'unique'} && $idata->{'columns'} eq "cust_uid_,${name}_",
                      "Expected a unique index fsu__${name}_ on (cust_uid_,${name}_), got ".
                      ($idata ? "($idata->{'columns'})" : 'none'));
    }

    $self->assert($indexes->{'fsi__itext_'} && !$indexes->{'fsi__itext_'}->{'unique'},
                  "Expected a non-unique fsi__itext_ index");

    # Same values in different containers are fine, in the same
    # container they are not.
    #
    my $c2=$odb->fetch('/Customers/c2');
    $order->put(uint => 1, ureal => 1.5, utext => 'A', itext => 'X');
    $c1->get('Orders')->put(o1 => $order);
    $c2->get('Orders')->put(o1 => $order);

    my $stored=1;
    try {
        # The SQL error is expected, keeping DBI's warning about it out
        # of the test output.
        #
        local $SIG{'__WARN__'}=sub { warn @_ unless $_[0] =~ /Duplicate entry/ };
        $c1->get('Orders')->put(o2 => $order);
    } otherwise {
        $stored=0;
    };
    $self->assert(!$stored,
                  "Succeeded storing a duplicate unique value in the same container");

    # Reloading with a consistency check and dropping must work too.
    #
    $odb=$self->reconnect;

    my $o1=$odb->fetch('/Customers/c1/Orders/o1');
    foreach my $name (sort keys %fields) {
        $o1->drop_placeholder($name);
    }

    $indexes=$self->get_table_indexes($table);
    my @left=grep { /^fs[iu]__/ } keys %$indexes;
    $self->assert(!@left,
                  "Expected no field indexes after dropping, got (@left)");
}

###############################################################################

sub test_multiple_same_class {
    my $self=shift;

    my $odb=$self->get_odb();

    my $customer=$odb->fetch('/Customers/c1');
    $self->assert(ref($customer),
                  "Can't fetch /Customers/c1");

    $customer->add_placeholder(name   => 'Orders',
                               type   => 'list',
                               class  => 'Data::Order',
                               key    => 'order_id');

    my $root=$odb->fetch('/');
    $self->assert(ref($root),
                  "Can't fetch reference to /");

    my $created=1;
    try {
        $root->add_placeholder(name      => 'rootorders',
                               type      => 'list',
                               class     => 'Data::Order',
                               key       => 'root_order_id',
                               connector => 'root_uid');
    } otherwise {
        $created=0;
    };
    $self->assert(! $created,
                  "Succeeded in creating second list of the same class");

    my $got=1;
    try {
        $root->get('rootorders');
    } otherwise {
        $got=0;
    };
    $self->assert(!$got,
                  "Succeeded in creating second list of the same class (After error! Weird..)");
}

###############################################################################

# Field descriptions for index transition tests: name => [ type, from, to ]
#
my %index_transitions=(
    none_index      => [ { type => 'text', maxlength => 50 }, { },              { index => 1 } ],
    none_unique     => [ { type => 'real' },                  { },              { unique => 1 } ],
    index_unique    => [ { type => 'integer' },               { index => 1 },   { index => 1, unique => 1 } ],
    unique_index    => [ { type => 'integer' },               { unique => 1 },  { index => 1 } ],
    index_none      => [ { type => 'blob', maxlength => 20 }, { index => 1 },   { } ],
    unique_none     => [ { type => 'integer' },               { unique => 1 },  { } ],
    unique_same     => [ { type => 'integer' },               { unique => 1 },  { index => 1, unique => 1 } ],
);

sub _index_transition_structure ($$) {
    my ($self,$step)=@_;

    my %fields=map {
        my $tr=$index_transitions{$_};
        ($_ => { %{$tr->[0]}, %{$tr->[$step]}, _force => 1 });
    } keys %index_transitions;

    return (
        Customers => {
            type        => 'list',
            class       => 'Data::Customer',
            key         => 'customer_id',
            structure   => {
                name => {
                    type        => 'text',
                    maxlength   => 40,
                },
                %fields,
                Orders => {
                    type        => 'list',
                    class       => 'Data::Order',
                    key         => 'order_id',
                    structure   => \%fields,
                },
            },
        },
    );
}

# Checks that both the field description and physical indexes match the
# expected state.
#
sub _check_index_state ($$$$) {
    my ($self,$obj,$step,$label)=@_;

    my $table=$obj->_class_description->{'table'};
    my $connector=$obj->_connector_field;

    my $indexes=$self->get_table_indexes($table);

    foreach my $name (sort keys %index_transitions) {
        my $want=$index_transitions{$name}->[$step];
        my $index=($want->{'index'} || $want->{'unique'}) ? 1 : 0;
        my $unique=$want->{'unique'} ? 1 : 0;

        my $desc=$obj->describe($name);
        $self->assert(($desc->{'index'} ? 1 : 0) == $index && ($desc->{'unique'} ? 1 : 0) == $unique,
                      "$label: expected index=$index unique=$unique in description of '$name', got ".
                      "index=".($desc->{'index'}//'undef')." unique=".($desc->{'unique'}//'undef'));

        my %expect;
        if($unique && $connector) {
            $expect{"fsu__${name}_"}="unique(${connector}_,${name}_)";
        }
        elsif($index) {
            $expect{"fsi__${name}_"}=($unique ? 'unique' : 'index')."(${name}_)";
        }

        my %got=map {
            ($_ => ($indexes->{$_}->{'unique'} ? 'unique' : 'index')."($indexes->{$_}->{'columns'})")
        } grep { /^fs[iu]__${name}_$/ } keys %$indexes;

        my $expect=join(' ',map { "$_=$expect{$_}" } sort keys %expect);
        my $got=join(' ',map { "$_=$got{$_}" } sort keys %got);

        $self->assert($expect eq $got,
                      "$label: expected indexes on '$name' in $table to be '$expect', got '$got'");
    }
}

sub test_build_structure_index {
    my $self=shift;
    my $odb=$self->get_odb;

    # Both customers have the same default values, unique fields could
    # not be created with both.
    #
    my $clist=$odb->fetch('/Customers');
    $clist->delete('c2');

    my $res=$odb->fetch('/')->build_structure($self->_index_transition_structure(1));
    $self->assert($res->{'changed'}==0,
                  "Expected no changes when creating, got $res->{'changed'}");

    # Distinct values for unique fields within each container, the same
    # values in different containers.
    #
    my $n=0;
    foreach my $cid (qw(c1 c2)) {
        my $is_new=!$clist->exists($cid);
        my $customer=$is_new ? $clist->get_new : $clist->get($cid);
        ++$n;
        $customer->put($_ => $n) foreach grep { $_ ne 'index_none' } keys %index_transitions;

        if($is_new) {
            $clist->put($cid => $customer);
            $customer=$clist->get($cid);
        }

        my $orders=$customer->get('Orders');
        foreach my $oid (qw(o1 o2)) {
            my $order=$orders->get_new;
            my $v=($oid eq 'o1' ? 1 : 2);
            $order->put($_ => $v) foreach grep { $_ ne 'index_none' } keys %index_transitions;
            $orders->put($oid => $order);
        }
    }

    $self->_check_index_state($odb->fetch('/Customers/c1'),1,'before');
    $self->_check_index_state($odb->fetch('/Customers/c1/Orders/o1'),1,'before');

    $res=$odb->fetch('/')->build_structure($self->_index_transition_structure(2));

    my $expect=2*(scalar(keys %index_transitions)-1);
    $self->assert($res->{'changed'}==$expect,
                  "Expected $expect changes, got $res->{'changed'}");

    $self->_check_index_state($odb->fetch('/Customers/c1'),2,'after');
    $self->_check_index_state($odb->fetch('/Customers/c1/Orders/o1'),2,'after');

    # Meta-data must have been stored, not just kept in memory
    #
    $odb=$self->reconnect;

    $self->_check_index_state($odb->fetch('/Customers/c1'),2,'reloaded');
    $self->_check_index_state($odb->fetch('/Customers/c1/Orders/o1'),2,'reloaded');

    $res=$odb->fetch('/')->build_structure($self->_index_transition_structure(2));
    $self->assert($res->{'changed'}==0,
                  "Expected no changes on repeated build, got $res->{'changed'}");

    # And back again
    #
    $res=$odb->fetch('/')->build_structure($self->_index_transition_structure(1));
    $self->assert($res->{'changed'}==$expect,
                  "Expected $expect changes on the way back, got $res->{'changed'}");

    $self->_check_index_state($odb->fetch('/Customers/c1'),1,'back');
    $self->_check_index_state($odb->fetch('/Customers/c1/Orders/o1'),1,'back');
}

###############################################################################

sub test_build_structure_index_errors {
    my $self=shift;
    my $odb=$self->get_odb;

    my $customer=$odb->fetch('/Customers/c1');

    my %structure=(
        long => {
            type        => 'text',
            maxlength   => 300,
        },
        dup => {
            type        => 'integer',
        },
        gone => {
            type        => 'integer',
            index       => 1,
        },
        pre => {
            type        => 'integer',
        },
        Orders => {
            type        => 'list',
            class       => 'Data::Order',
            key         => 'order_id',
            structure   => {
                odup => {
                    type        => 'integer',
                },
            },
        },
    );

    $_->{'_force'}=1 foreach values %structure;
    $structure{'Orders'}->{'structure'}->{'odup'}->{'_force'}=1;

    $odb->fetch('/Customers/c2')->build_structure(\%structure);

    my $try_build=sub {
        my ($obj,$structure)=@_;
        my $error;
        try {
            $obj->build_structure($structure);
        } otherwise {
            $error=''.shift;
        };
        return $error;
    };

    # Too long for an index
    #
    my $error=$try_build->($customer,{ long => { %{$structure{'long'}}, index => 1 } });
    $self->assert(defined $error && $error =~ /too long for an index/,
                  "Expected an error indexing a long text field, got ".($error // 'none'));
    $self->assert(!$customer->describe('long')->{'index'},
                  "Index on 'long' got into the description after an error");

    # Duplicates in a top level list -- both customers have the
    # default value.
    #
    my $table=$customer->_class_description->{'table'};

    $error=$try_build->($customer,{ dup => { %{$structure{'dup'}}, unique => 1, _force => 1 } });
    $self->assert(defined $error && $error =~ /duplicate values/,
                  "Expected a duplicates error on 'dup', got ".($error // 'none'));
    $self->assert(!$customer->describe('dup')->{'unique'} && !$customer->describe('dup')->{'index'},
                  "Index on 'dup' got into the description after an error");
    $self->assert(!grep({ /__dup_$/ } keys %{$self->get_table_indexes($table)}),
                  "Index on 'dup' got into the database after an error");

    # Duplicates within one container
    #
    my $orders=$customer->get('Orders');
    my $order=$orders->get_new;
    $orders->put(o1 => $order);
    $orders->put(o2 => $order);
    $order=$orders->get('o1');

    $error=$try_build->($order,{ odup => { type => 'integer', unique => 1, _force => 1 } });
    $self->assert(defined $error && $error =~ /duplicate values within the same container/,
                  "Expected a duplicates error on 'odup', got ".($error // 'none'));

    $orders->get('o2')->put(odup => 1);

    $error=$try_build->($order,{ odup => { type => 'integer', unique => 1, _force => 1 } });
    $self->assert(!defined $error,
                  "Expected 'odup' to become unique, got ".($error // 'no error'));

    # Physical indexes not matching the meta-data, as if an earlier
    # change was interrupted after altering the table.
    #
    my $cn=$odb->_driver->connector;
    $cn->sql_do("ALTER TABLE $table DROP INDEX fsi__gone_");
    $cn->sql_do("ALTER TABLE $table ADD INDEX fsi__pre_ (pre_)");

    $error=$try_build->($customer,{
        gone    => { type => 'integer', _force => 1 },
        pre     => { type => 'integer', index => 1, _force => 1 },
    });
    $self->assert(!defined $error,
                  "Expected recovery from mismatched indexes, got ".($error // 'no error'));

    my $indexes=$self->get_table_indexes($table);
    $self->assert(!$indexes->{'fsi__gone_'},
                  "Expected no index on 'gone'");
    $self->assert($indexes->{'fsi__pre_'} && !$indexes->{'fsi__pre_'}->{'unique'},
                  "Expected a non-unique index on 'pre'");
    $self->assert($customer->describe('pre')->{'index'} && !$customer->describe('gone')->{'index'},
                  "Expected descriptions to follow the structure");
}

###############################################################################

sub test_build_structure {
    my $self=shift;
    my $odb=$self->get_odb;

    my $cust=$odb->fetch('/Customers/c1');

    # Otherwise UNIQUE option would not work
    #
    $odb->fetch('/Customers')->delete('c2');

    my %structure=(
        name => {
            type => 'text',
            maxlength => 40,
        },
        text => {
            type => 'text',
            maxlength => 200,
            index => 1,
        },
        blob => {
            type => 'blob',
            maxlength => 10000,
        },
        integer => {
            type => 'integer',
            minvalue => -100,
            maxvalue => 100
        },
        uns => {
            type => 'integer',
            minvalue => 0,
        },
        bi1 => {
            type        => 'integer',
            minvalue    => 0,
            maxvalue    => 999_999_999_999,
        },
        bi2 => {
            type        => 'integer',
            minvalue    => -888_888_888_888,
            maxvalue    => 888_888_888_888,
        },
        uq => {
            type => 'real',
            minvalue => 123,
            maxvalue => 234,
            unique => 1,
        },
        Orders => {
            type      => 'list',
            class     => 'Data::Order',
            key       => 'order_id',
            structure => {
                total => {
                    type => 'real',
                    default => 123.34,
                },
                foo => {
                    type => 'text',
                    maxlength => 50,
                },
            },
        },
    );

    my $res=$cust->build_structure(\%structure);

    $self->assert($res && ref $res eq 'HASH',
        "Expected a hash from build_structure (A)");

    $self->assert($res->{'added'} == 10,
        "Expected build_structure to report 8 additions (A)");

    $self->assert($res->{'changed'} == 0,
        "Expected build_structure to report no changes (A)");

    $self->assert(!@{$res->{'orphans'}},
        "Expected build_structure to report no orphans (A)");

    foreach my $name (qw(name text integer bi1 bi2 uns Orders)) {
        $self->assert($cust->exists($name),
                      "Field ($name) doesn't exist after build_structure()");

        if($name eq 'uns') {
            my $min=$cust->describe($name)->{minvalue};
            $self->assert($min == $structure{uns}->{minvalue},
                          "Minvalue is wrong for 'uns' ($min)");
            my $max=$cust->describe($name)->{maxvalue};
            $self->assert($max == 0xFFFFFFFF,
                          "Maxvalue is wrong for 'uns' ($max)");
        }
    }

    $self->assert($cust->describe('blob')->{'maxlength'} == 10000,
        "Maxlength is not 10000 on 'blob'");

    # Reconnecting to the database, getting a new database object with a
    # new structure loaded from disk.
    #
    $odb=$self->reconnect();
    $cust=$odb->fetch('/Customers/c1');

    # Checking how field length and charset changes work
    #
    $structure{'name'}->{'charset'}='latin1';
    $structure{'name'}->{'_force'}=1;

    $cust->build_structure(\%structure);

    $odb=$self->reconnect();
    $cust=$odb->fetch('/Customers/c1');

    $self->assert($cust->describe('name')->{'charset'} eq 'latin1',
        "Failed to change charset to 'latin1' on 'name'");

    my @changes = (
        ['blob',    'maxlength' => 20000],
        ['name',    'maxlength' => 50],
        ['name',    'charset'   => 'utf8'],
        ['text',    'charset'   => 'utf8'],
        ['integer', 'minvalue'  => -1],
        ['integer', 'maxvalue'  => 99999],          # 24-bit signed
        ['uns',     'maxvalue'  => 5_555_555_555],  # 64-bit unsigned
    );

    foreach my $change (@changes) {
        $structure{$change->[0]}->{$change->[1]} = $change->[2];
        $structure{$change->[0]}->{'_force'} = 1;
    }

    $res = $cust->build_structure(\%structure);

    $self->assert($res->{'changed'} == scalar(@changes),
        "Expected build_structure to report " . scalar(@changes) . " changes, got $res->{'changed'} (B)");

    $odb=$self->reconnect();
    $cust=$odb->fetch('/Customers/c1');

    foreach my $change (@changes) {
        $self->assert('' . $cust->describe($change->[0])->{$change->[1]} eq '' . $change->[2],
            "Failed to change '$change->[1]' to '$change->[2]' on '$change->[0]'");
    }

    # A new field
    #
    $structure{newf}={
        type => 'real',
        minvalue => 123,
        maxvalue => 234,
        index => 1,
    };

    $res=$cust->build_structure(\%structure);

    $self->assert($res->{'added'} == 1,
        "Expected build_structure to report 1 added (C)");

    foreach my $name (qw(newf name text integer uns Orders)) {
        $self->assert($cust->exists($name),
                      "Field ($name) doesn't exist after build_structure()");

        next unless $name eq 'newf';
        $self->assert($cust->describe($name)->{index},
                      "No indication of index in the created field ($name)");
    }

    # Removing some fields from the structure prototype and checking
    # that build structure returns the difference between on-disk and
    # given.
    #
    delete $structure{'blob'};
    delete $structure{'uq'};
    delete $structure{'Orders'}->{'structure'}->{'foo'};

    $odb=$self->reconnect();

    $res=$cust->build_structure(\%structure);

    $self->assert($res && ref $res eq 'HASH',
        "Expected a hash from build_structure (D)");

    $self->assert($res->{'added'} == 0,
        "Expected build_structure to report no additions (D)");

    $self->assert($res->{'changed'} == 0,
        "Expected build_structure to report no changes (D)");

    $self->assert(@{$res->{'orphans'}} == 3,
        "Expected build_structure to report 3 orphans (D)");

    # Actually dropping orphans and checking results
    #
    $cust->sync_structure(\%structure);

    $self->assert(! $cust->describe('blob'),
        "Expected 'blob' to be gone");

    $self->assert(! $cust->describe('uq'),
        "Expected 'uq' to be gone");

    $self->assert(! $cust->get('Orders')->get_new()->describe('foo'),
        "Expected 'Orders/foo' to be gone");

    # Whole table
    #
    delete $structure{'Orders'};

    $cust->sync_structure(\%structure);

    $self->assert(! $cust->describe('Orders'),
        "Expected 'Orders' to be gone");
}

###############################################################################

1;
