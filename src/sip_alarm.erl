-module(sip_alarm).
-behaviour(gen_server).

-export([start_link/0, stop/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_continue/2, handle_info/2, terminate/2, code_change/3]).
-export([time_diff_in_seconds/1, parse_time_int/1,delete_alarm_find/3, check_alarm_started/3, get_and_set_alarms/0]).

-record(alarm, {id, tref, contact,time}).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

init(_Args) ->
    {ok, [], {continue, restore_db}}.

handle_call(stop, _From, State) ->
    {stop, normal, stopped, State};

handle_call({start_alarm, Contact, User}, _From, State) ->
    Number = string:tokens(binary_to_list(User), "*#"),
    [VASNumber, Id, Time] = Number,
    To = "sip:" ++ VASNumber ++ "*" ++ Id ++ "@127.0.0.1",

    case parse_time_int(list_to_integer(Time)) of
        {ok, {_Hour, _Min}} ->
            Seconds = time_diff_in_seconds(list_to_integer(Time)),
            case check_alarm_started(State, Id, Contact) of
                true ->
                    {reply, {error, alarm_found}, State};
                false ->
                    {ok, Tref} = timer:apply_after(Seconds * 1000, gen_server,cast,[sip_client, {start_invite, Contact, To, Id}]),
                    sip_db:add_alarm(Id, Tref, Contact, Time),
                    sip_db:print_table(alarm),
                    NewState = [#alarm{id = Id, tref = Tref, contact = Contact, time = Time} | State],
                    io:format("NewState: ~p~n", [NewState]),
                    {reply, Seconds, NewState}
            end;
        {error, invalid_time} ->
            {reply, {error, invalid_time_alarm}, State}
    end;

handle_call({delete_alarm, Contact, Id}, _From, State) ->
    case check_alarm_started(State, Id, Contact) of
        true ->
            [{alarm, Id, Tref, Contact, _Time}] = lists:filter(
                fun(#alarm{id = TargetId, contact = TargetContact}) ->
                    Id =:= TargetId andalso Contact =:= TargetContact
                end
            ,State),
            timer:cancel(Tref),
            sip_db:delete_alarm(Id, Contact),
            sip_db:print_table(alarm),
            NewState = delete_alarm_find(State, Id, Contact),
            io:format("NewState: ~p~n", [NewState]),
            {reply, {ok, delete}, NewState};
        false ->
            {reply, {error, alarm_not_found}, State}
    end;

handle_call({check_alarm, Contact, Id}, _From, State) ->
    case check_alarm_started(State, Id, Contact) of
        true ->
            {reply, {ok, alarm_found}, State};
        false ->
            {reply, {error, alarm_not_found}, State}
    end.

handle_cast({check_db_for_alarm, Alarm}, State) ->
    To = "sip:4802" ++ "*" ++ Alarm#alarm.id ++ "@127.0.0.1",
    case Alarm of
        {_ ,_ , _ ,_, _} ->
            case parse_time_int(list_to_integer(Alarm#alarm.time)) of
                {ok, {_Hour, _Min}} ->
                    Seconds = time_diff_in_seconds(list_to_integer(Alarm#alarm.time)),
                    timer:cancel(Alarm#alarm.tref),
                    {ok, Tref} = timer:apply_after(Seconds * 1000, gen_server,cast,[sip_client, {start_invite, Alarm#alarm.contact, To, Alarm#alarm.id}]),
                    sip_db:print_table(alarm),
                    NewState = [#alarm{id = Alarm#alarm.id, tref = Tref, contact = Alarm#alarm.contact, time = Alarm#alarm.time} | State],
                    sip_db:delete_alarm(Alarm#alarm.id,Alarm#alarm.contact),
                    sip_db:add_alarm(Alarm#alarm.id, Tref, Alarm#alarm.contact, Alarm#alarm.time),
                    io:format("NewState: ~p~n", [NewState]),
                    {noreply, NewState}
             end;
        _ ->
            {noreply, State}
    end;

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_continue(restore_db, State) ->
    mnesia:wait_for_tables([alarm], 5000),
    get_and_set_alarms(),
    {noreply, State}.

handle_info(_Info, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.

stop(Name) ->
    gen_server:call(Name, stop).

delete_alarm_find(Alarms, TargetId, TargetContact) ->
    lists:filter(
        fun(#alarm{id = Id, contact = Contact}) ->
            Id /= TargetId orelse Contact /= TargetContact
        end
        ,Alarms
    ).

check_alarm_started(Alarms, TargetId, TargetContact) ->
    lists:any(
        fun(#alarm{id = Id, contact = Contact}) ->
            Id =:= TargetId andalso Contact =:= TargetContact
        end,
        Alarms
    ).

time_diff_in_seconds(TimeInt) ->
    {ok ,{Hour, Min}} = parse_time_int(TimeInt),
    {{_Year, _Month, _Day}, {CurHour, CurMin, CurSec}} = calendar:local_time(),
    TargetTime = {Hour, Min, 0},
    CurrentTime = {CurHour, CurMin, CurSec},
    Diff =
        case calendar:time_to_seconds(TargetTime) - calendar:time_to_seconds(CurrentTime) of
            Secs when Secs >= 0 ->
                Secs;
            _ ->
                86400 - calendar:time_to_seconds(CurrentTime) + calendar:time_to_seconds(TargetTime)
        end,
    Diff.

parse_time_int(TimeInt) ->
    Hour = TimeInt div 100,
    Min = TimeInt rem 100,
    case {Hour, Min} of
        {H, M} when H >= 0, H =< 23, M >= 0, M =< 59 ->
            {ok, {H, M}};
        _ ->
            {error, invalid_time}
    end.

get_and_set_alarms() ->
    F = fun() ->
        mnesia:foldl(
            fun(Alarm, Acc) ->
                gen_server:cast(sip_alarm, {check_db_for_alarm, Alarm}),
                [Alarm | Acc]
            end,
            [],
            alarm
        )
    end,
    mnesia:activity(transaction, F).