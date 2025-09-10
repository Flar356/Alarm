-module(sip_tests).
-include_lib("eunit/include/eunit.hrl").

-record(alarm, {id, tref, contact,time}).
-record(state, {role, master_node, slave_node,role_defined}).

ensure_started() ->
    case whereis(sip_alarm) of
        undefined -> 
            case sip_alarm:start_link() of
                {ok, _Pid} -> ok;
                {error, {already_started, _Pid}} -> ok
            end;
        _Pid -> ok
    end.

sip_test_() ->
    [
        fun test_start_alarm/0,
        fun test_start_alarm_duplicate/0,
        fun test_start_alarm_invalid_time/0,
        fun test_delete_alarm/0,
        fun test_check_alarm/0,
        fun test_parse_time_int_edge_cases/0,
        %fun test_invalid_user_format/0,
        fun test_check_db_for_alarm/0,
        fun test_find_nonexistent_alarm/0,
        fun test_delete_nonexistent_alarm/0,
        fun test_print_table/0,
        fun test_add_delete_user/0,
        fun test_find_pass_userauth/0,
        fun test_find_user_no_auth/0,
        fun test_duplicate_phone/0,
        %fun test_get_and_set_alarms/0,
        fun test_start_link/0,
        fun test_choose_role/0,
        %fun test_nodedown_other_node/0,        
        fun test_handle_call_stop/0        
    ].

setup() ->
    {ok, Orig} = file:read_file("priv/users.json"),
    {Orig, fun() -> file:write_file("priv/users.json", Orig) end}.

test_start_alarm() ->
    case whereis(sip_alarm) of
        undefined ->
            {ok, _Pid} = sip_alarm:start_link();
        _Pid -> ok
    end,

    Contact = <<"sip:test@127.0.0.1">>,
    User = <<"4802*test1*1200">>,

    Reply = gen_server:call(sip_alarm, {start_alarm, Contact, User}),
    ?assertMatch(_Seconds, Reply).

test_start_alarm_duplicate() ->
    _ = ensure_started(),
    Contact = <<"sip:test@127.0.0.1">>,
    User = <<"4802*test1*1200">>,
    gen_server:call(sip_alarm, {start_alarm, Contact, User}),
    Reply2 = gen_server:call(sip_alarm, {start_alarm, Contact, User}),
    ?assertEqual({error, alarm_found}, Reply2).

test_start_alarm_invalid_time() ->
    _ = ensure_started(),
    Contact = <<"sip:test@127.0.0.1">>,
    User = <<"4802*test1*2561">>,
    Reply = gen_server:call(sip_alarm, {start_alarm, Contact, User}),
    ?assertEqual({error, invalid_time_alarm}, Reply).

test_delete_alarm() ->
    _ = ensure_started(),
    Contact = <<"sip:test@127.0.0.1">>,
    User = <<"4802*test1*1200">>,
    ?assertMatch(_Seconds, gen_server:call(sip_alarm, {start_alarm, Contact, User})),
    ?assertEqual(true, sip_db:find_alarm("test1", Contact)),
    Reply = gen_server:call(sip_alarm, {delete_alarm, Contact, "test1"}),
    ?assertEqual({ok, delete}, Reply),
    ?assertEqual(false, sip_db:find_alarm("test1", Contact)).

test_check_alarm() ->
    _ = ensure_started(),
    Contact = <<"sip:test@127.0.0.1">>,
    User = <<"4802*test1*1200">>,
    ?assertMatch(_Seconds, gen_server:call(sip_alarm, {start_alarm, Contact, User})),
    ?assertEqual({ok, alarm_found}, gen_server:call(sip_alarm, {check_alarm, Contact, "test1"})),
    ?assertEqual({error, alarm_not_found}, gen_server:call(sip_alarm, {check_alarm, Contact, "test2"})).

test_parse_time_int_edge_cases() ->
    ?assertEqual({ok, {23, 59}}, sip_alarm:parse_time_int(2359)),
    ?assertEqual({ok, {0, 0}}, sip_alarm:parse_time_int(0)),
    ?assertEqual({error, invalid_time}, sip_alarm:parse_time_int(2400)),
    ?assertEqual({error, invalid_time}, sip_alarm:parse_time_int(0060)).

% test_invalid_user_format() ->
%     _ = ensure_started(),
%     Contact = <<"sip:test@127.0.0.1">>,
%     User = <<"4802*1200">>,
%     Reply = gen_server:call(sip_alarm, {start_alarm, Contact, User}),
%     ?assertEqual({error, invalid_user_format}, Reply).

test_get_and_set_alarms() ->
    _ = ensure_started(),
    Contact = <<"sip:test@127.0.0.1">>,
    User1 = <<"4802*test1*1200">>,
    User2 = <<"4803*test2*1300">>,
    ?assertMatch(_Seconds, gen_server:call(sip_alarm, {start_alarm, Contact, User1})),
    ?assertMatch(_Seconds, gen_server:call(sip_alarm, {start_alarm, Contact, User2})),
    sip_alarm:stop(sip_alarm),
    {ok, _Pid} = sip_alarm:start_link(),
    sip_alarm:get_and_set_alarms(),
    ?assertEqual({ok, alarm_found}, gen_server:call(sip_alarm, {check_alarm, Contact, "test1"})),
    ?assertEqual({ok, alarm_found}, gen_server:call(sip_alarm, {check_alarm, Contact, "test2"})).

test_check_db_for_alarm() ->
    Id = "test1",
    Contact = "sip:alice@127.0.0.1",
    DummyTref = make_ref(),
    Time = "1245",
    ok = mnesia:activity(transaction, fun() ->
        mnesia:write(#alarm{id=Id, tref=DummyTref, contact=Contact, time=Time})
    end),
    timer:sleep(100),
    ?assertEqual(true, sip_db:find_alarm(Id, Contact)).

test_find_nonexistent_alarm() ->
    false = sip_db:find_alarm("nonexistent_id", "nonexistent_contact").

test_delete_nonexistent_alarm() ->
    {error, not_found} = sip_db:delete_alarm("ghost", "nobody").

test_print_table() ->
    sip_db:print_table(alarm),
    ok.
   
test_add_delete_user() ->
    {setup,
     fun setup/0,
     fun({_Orig, Cleanup}) ->
         ok = sip_server:add_to_json("Test User", "9999", "yes", "9999", "pass123"),
         Users = sip_server:get_users_from_json(),
         ?assert(lists:any(fun(U) ->
             maps:get(<<"userPhone">>, U) =:= <<"9999">>
         end, Users)),
         ok = sip_server:delete_from_json("9999"),
         Users2 = sip_server:get_users_from_json(),
         ?assertNot(lists:any(fun(U) ->
             maps:get(<<"userPhone">>, U) =:= <<"9999">>
         end, Users2)),
         Cleanup()
     end}.

test_find_pass_userauth() ->
    {setup,
     fun setup/0,
     fun({_Orig, Cleanup}) ->
         ok = sip_server:add_to_json("Login User", "8888", "yes", "login8888", "secret"),
         Password = sip_server:find_pass_userauth("login8888"),
         ?assertEqual(<<"secret">>, Password),
         ok = sip_server:delete_from_json("8888"),
         Cleanup()
     end}.


test_find_user_no_auth() ->
    {setup,
     fun setup/0,
     fun({_Orig, Cleanup}) ->
         ok = sip_server:add_to_json("NoAuth User", "7777", "no", "", ""),
         Found = sip_server:find_user_no_auth("7777"),
         ?assert(length(Found) == 1),
         ok = sip_server:delete_from_json("7777"),
         Cleanup()
     end}.

test_duplicate_phone() ->
    {setup,
     fun setup/0,
     fun({_Orig, Cleanup}) ->
         ok = sip_server:add_to_json("Dup User", "6666", "yes", "dupuser", "pass"),
         {error, number_is_already_defined} = sip_server:add_to_json("Dup User2", "6666", "yes", "dupuser2", "pass2"),
         ok = sip_server:delete_from_json("6666"),
         Cleanup()
     end}.


test_start_link() ->
    case whereis(sip_slave) of
        undefined ->
            Result = sip_slave:start_link(),
            ?assertMatch({ok, _Pid}, Result),
            {ok, Pid} = Result,
            gen_server:stop(Pid);
        Pid ->
            ?assert(is_pid(Pid)),
            gen_server:stop(Pid)
    end.


test_choose_role() ->
    case whereis(sip_slave) of
        undefined ->
            {ok, Pid} = sip_slave:start_link();
        Pid ->
            ok
    end,
    gen_server:cast(Pid, {choose_role}),
    timer:sleep(150),
    State = sys:get_state(Pid),
    Role = State#state.role,
    ?assert(lists:member(Role, [master, slave, undefined, temp_master])),
    gen_server:stop(Pid).




test_nodedown_other_node() ->
    case whereis(sip_slave) of
        undefined ->
            {ok, Pid} = sip_slave:start_link();
        Pid ->
            ok
    end,
    Node = list_to_atom("nonexistent@nohost"),
    sys:replace_state(Pid, fun(State) -> State#state{master_node = node(), role = master} end),
    gen_server:cast(Pid, {nodedown, Node}),
    timer:sleep(100),
    State = sys:get_state(Pid),
    ?assertEqual(master, State#state.role),
    gen_server:stop(Pid).


test_handle_call_stop() ->
    case whereis(sip_slave) of
        undefined ->
            {ok, Pid} = sip_slave:start_link();
        Pid ->
            ok
    end,
    ?assertEqual(stopped, gen_server:call(Pid, stop)).