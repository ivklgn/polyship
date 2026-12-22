# Read one Claude Code stream. Only the final answer belongs in the review log.
# Neither assistant prose nor a nested session can certify a Skill invocation.
use strict;
use warnings;
use JSON::PP;
use Encode qw(encode_utf8);

# Generate the invocation ID here, before starting the reviewer. An otherwise
# valid event stream from a previous attempt must fail even on the same HEAD.
if (@ARGV == 1 && $ARGV[0] eq '--id') {
    open my $random, '<', '/dev/urandom' or die "ship: cannot open random source\n";
    read($random, my $bytes, 16) == 16 or die "ship: cannot create review ID\n";
    # Claude takes a UUID. Set the version and variant bits for UUIDv4.
    my ($a, $b, $c, $d, $e) = unpack('H8 H4 n n H12', $bytes);
    printf "%s-%s-%04x-%04x-%s\n", $a, $b, ($c & 0xfff) | 0x4000, ($d & 0x3fff) | 0x8000, $e;
    exit 0;
}
my ($skill, $session) = @ARGV;
my $answer;
my %calls;
sub blocked {
    print STDERR "ship: cannot verify skill $skill: $_[0]\n";
    exit 1;
}

while (my $line = <STDIN>) {
    my $event = eval { decode_json($line) };
    blocked("invalid Claude event") unless ref($event) eq 'HASH';
    blocked("events after final result") if defined $answer;
    next if defined $event->{parent_tool_use_id};
    my $type = $event->{type} // '';
    next unless $type =~ /\A(?:assistant|user|result|system)\z/;
    my $sid = $event->{session_id};
    blocked("missing session ID") unless defined $sid && !ref($sid) && length $sid;
    blocked("wrong session") unless defined $session && $session eq $sid;

    if ($type eq 'result') {
        blocked("unsuccessful Claude result") unless ($event->{subtype} // '') eq 'success'
            && JSON::PP::is_bool($event->{is_error}) && !$event->{is_error};
        my $denials = $event->{permission_denials} // [];
        blocked("invalid denial list") unless ref($denials) eq 'ARRAY';
        for my $denial (@$denials) {
            blocked("invalid denial") unless ref($denial) eq 'HASH';
            blocked("permission denied") if exists $calls{$denial->{tool_use_id} // ''}
                || (($denial->{tool_name} // '') eq 'Skill' && ref($denial->{tool_input}) eq 'HASH'
                    && ($denial->{tool_input}{skill} // '') eq $skill);
        }
        $answer = $event->{result};
        blocked("missing final answer") unless defined $answer && !ref($answer) && $answer =~ /\S/;
        next;
    }
    if ($type eq 'system') {
        blocked("permission denied") if ($event->{subtype} // '') eq 'permission_denied'
            && exists $calls{$event->{tool_use_id} // ''};
        next;
    }
    blocked("invalid message") unless ref($event->{message}) eq 'HASH';
    my $blocks = $event->{message}{content};
    next unless ref($blocks) eq 'ARRAY';
    for my $block (@$blocks) {
        blocked("invalid message block") unless ref($block) eq 'HASH' && defined $block->{type};
        if ($type eq 'assistant' && $block->{type} eq 'tool_use'
            && ($block->{name} // '') eq 'Skill' && ref($block->{input}) eq 'HASH'
            && ($block->{input}{skill} // '') eq $skill) {
            my $id = $block->{id};
            blocked("invalid Skill call ID") unless defined $id && !ref($id) && length($id) && !exists $calls{$id};
            $calls{$id} = 0;
        }
        next unless $type eq 'user' && $block->{type} eq 'tool_result';
        my $id = $block->{tool_use_id} // '';
        next unless exists $calls{$id};
        blocked("duplicate Skill result") if $calls{$id};
        blocked("Skill failed or permission denied") if $block->{is_error};
        my $result = $event->{tool_use_result};
        blocked("unconfirmed Skill result") unless ref($result) eq 'HASH'
            && JSON::PP::is_bool($result->{success}) && $result->{success}
            && ($result->{commandName} // '') eq $skill;
        $calls{$id} = 1;
    }
}
blocked("missing final result") unless defined $answer;
blocked("no matching successful Skill call") unless keys %calls && !grep { !$_ } values %calls;
print encode_utf8($answer), "\n";
