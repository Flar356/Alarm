-module(sip_client).
-behaviour(gen_server).

-export([stop/1, start_link/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

handle_call(_Msg,_From,_State) ->
    {reply, ok, _State};

handle_call(stop, _From, State) ->
    {stop, normal, stopped, State}.

stop(Name) ->
    gen_server:call(Name, stop).

init(_Args) ->
    {ok, []}.

handle_cast({start_invite, TargetUri, To, Id}, State) ->
    io:format("To: ~p~n", [To]),
    nksip_uac:invite(client1, TargetUri, [{from, To}, auto_2xx_ack, async]),
    gen_server:call(sip_alarm, {delete_alarm, TargetUri, Id}),
    {noreply, State};

handle_cast(_Msg, State) ->
    {noreply, State}.

handle_info(_Info, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.
