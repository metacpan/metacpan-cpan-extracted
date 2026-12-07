package AnyEvent::MCP::MQTT;

use common::sense;
use parent 'AnyEvent::MQTT';

# The underlying client defaults to MQTT 3.1, caches retained messages
# without a bound, and reconnects on some errors. This server owns those
# policies instead. Keep its packet codec, transport and QoS machinery.

sub _write_now {
   my $self = shift;

   if (@_ && $_[0]->message_type == 1) {
      @{$_[0]}{qw(protocol_name protocol_version)} = ("MQTT", 4);
   }

   $self->SUPER::_write_now (@_)
}

sub _publish_locally {
   my ($self, $message) = @_;

   # also accept PUBLISH before SUBACK, as allowed by MQTT 3.1.1.
   $self->{on_message}->($message) if $self->{on_message};
   1
}

sub anyevent_read_type {
   my ($handle, $cb) = @_;

   sub {
      my ($handle) = @_;
      my $buf = \$handle->{rbuf};

      while (length $$buf >= 2) {
         # bound packet length before handing a frame to the legacy codec.
         my ($len, $pos) = (0, 1);
         for (0..3) {
            return if length $$buf <= $pos;
            my $byte = ord substr $$buf, $pos++, 1;
            $len |= ($byte & 127) << (7 * $_);
            last unless $byte & 128;
            return $cb->($handle, undef, "Invalid MQTT packet length") if $_ == 3;
         }
         return $cb->($handle, undef, "MQTT packet too large") if $len > 2 * 1024 * 1024;
         return if length $$buf < $pos + $len;

         my $packet = substr $$buf, 0, $pos + $len, "";
         my $msg = eval { Net::MQTT::Message->new_from_bytes ($packet) };
         return $cb->($handle, undef, "Invalid MQTT packet") unless $msg;
         if ($msg->message_type == 9) {
            # Net::MQTT 1.163170 masks SUBACK return codes with & 3,
            # silently converting the MQTT 3.1.1 refusal (0x80) to QoS 0.
            $msg->{qos_levels} = [unpack "C*", substr $packet, $pos + 2];
         }
         $cb->($handle, $msg);
         return unless $handle->{fh};
      }
      return
   }
}

sub _reconnect {
   # callers choose whether and when to establish a fresh clean session.
}

sub cleanup {
   my ($self) = @_;

   # closing a clean session is sufficient; do not queue DISCONNECT on
   # an already failed transport or keep outstanding ACK timers alive.
   (delete $self->{handle})->destroy if $self->{handle};
   delete @$self{qw(connected wait _waiting _keep_alive_handle _keep_alive_waiting connect_cv
      _sub _sub_pending _sub_pending_by_message_id _unsub_pending _unsub_pending_by_message_id _sub_reconnect messages)};
   $self->{write_queue} = [];
   $self->{inflight} = {};
}

1;
