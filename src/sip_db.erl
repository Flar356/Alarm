-module(sip_db).

-export([install/1]).
-export([add_alarm/4, find_alarm/2, delete_alarm/2, print_table/1]).

-record(alarm, {id, tref, contact,time}).

install(master) ->
    Nodes = [node()|nodes()],
    rpc:multicall(Nodes, application, stop, [mnesia]),
    case mnesia:create_schema(Nodes) of
        ok ->
            rpc:multicall(Nodes, application, start, [mnesia]),
            mnesia:create_table(alarm,
                                [{attributes, record_info(fields, alarm)},
                                {disc_copies, Nodes}]);
        {error, _Reason} ->
            rpc:multicall(Nodes, application, start, [mnesia]),
            ok
    end;

install(change) ->
    [Node] = nodes(),
    case rpc:call(Node, mnesia, system_info, [tables]) of
        [_A,_B] ->
            ok;
        [_A] ->
            mnesia:change_config(extra_db_nodes, nodes()),
            Info =  rpc:call(Node, mnesia, table_info, [alarm, storage_type]),
            case Info of
                unknown ->
                    rpc:call(Node, mnesia, change_table_copy_type, [schema, Node, disc_copies]),
                    mnesia:add_table_copy(alarm, Node, disc_copies),
                    rpc:call(Node, mnesia, wait_for_tables, [[alarm], 5000]);
                _ ->
                    ok
            end,
            io:format("Info~n~p",[Info])
    end.

add_alarm(Id, Tref, Contact, Time) ->
    F = fun() ->
        mnesia:write(#alarm{id=Id,
                                contact=Contact,
                                tref=Tref,
                                time=Time})
    end,
    mnesia:activity(transaction, F).

find_alarm(Id, Contact) ->
    Match = #alarm{id = Id, contact = Contact, tref = '_', time = '_'},
    F = fun() ->
        case mnesia:match_object(Match) of
            [] ->
                false;
            [#alarm{} | _] ->
                true
        end
    end,
    mnesia:activity(transaction, F).

delete_alarm(Id, Contact) ->
    Match = #alarm{id = Id, contact = Contact, tref = '_', time = '_'},
    F = fun() ->
        case mnesia:match_object(Match) of
            [] ->
                {error, not_found};
            [Record | _] ->
                mnesia:delete_object(Record),
                {ok, deleted}
        end
    end,
    mnesia:activity(transaction, F).

print_table(Table) ->
    F = fun() ->
        Keys = mnesia:all_keys(Table),
        lists:foreach(
            fun(Key) ->
                Records = mnesia:read(Table, Key),
                io:format("~p~n", [Records])
            end,
            Keys
        )
    end,
    mnesia:activity(transaction, F).