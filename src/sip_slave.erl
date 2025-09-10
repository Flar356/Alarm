-module(sip_slave).
-behaviour(gen_server).

-export([start_link/0]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, code_change/3]).

-record(state, {role, master_node, slave_node,role_defined}).

start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

init([]) ->
    {ok, FirstNode} = application:get_env(sip, first_node),
    {ok, SecondNode} = application:get_env(sip, second_node),
    io:format("1:~p~n 2:~p~n",[FirstNode, SecondNode]),
    net_kernel:connect_node(FirstNode),
    net_kernel:connect_node(SecondNode),
    net_kernel:monitor_nodes(true),
    erlang:send_after(100, self(), choose_role),
    {ok, #state{role=undefined}}.

handle_info(choose_role, State) ->
    {ok, FirstNode} = application:get_env(sip, first_node),
    {ok, SecondNode} = application:get_env(sip, second_node),
    case nodes()  of
        [SecondNode] -> % I`m first Node
            FirstNodeRoll = rand:uniform(12),
            SecondNodeRoll = rand:uniform(12),
            io:format("FirstNodeRoll: ~p, SecondNodeRoll ~p ",[FirstNodeRoll,SecondNodeRoll]),
            case FirstNodeRoll > SecondNodeRoll of
                true ->
                    {sip_slave, FirstNode} ! become_master,
                    {sip_slave, SecondNode} ! become_slave,
                    {noreply, State#state{role=master, master_node=FirstNode, slave_node = SecondNode}};
                false ->
                    {sip_slave, SecondNode} ! become_master,
                    {sip_slave, FirstNode} ! become_slave,
                    {noreply,State#state{role=slave, master_node=SecondNode, slave_node = FirstNode}}
            end;

        [FirstNode] -> % I`m second Node
            FirstNodeRoll = rand:uniform(12),
            SecondNodeRoll = rand:uniform(12),
            io:format("FirstNodeRoll: ~p, SecondNodeRoll ~p~n ",[FirstNodeRoll,SecondNodeRoll]),
            case FirstNodeRoll > SecondNodeRoll of
                true ->
                    {sip_slave, FirstNode} ! become_master,
                    {sip_slave, SecondNode} ! become_slave,
                    {noreply, State#state{role=slave, master_node=FirstNode, slave_node = SecondNode}};
                false ->
                    {sip_slave, SecondNode} ! become_master,
                    {sip_slave, FirstNode} ! become_slave,
                    {noreply,State#state{role=master, master_node=SecondNode, slave_node = FirstNode}}
            end;
        _ ->
            {sip_slave, node()} ! become_master_solo,
            {noreply, State}
    end;

handle_info(become_master_solo, State) ->
    io:format("Become master message"),
    sip_db:install(master),
    add_children(),
    {noreply, State#state{role=master, master_node=node(), slave_node = undefined}};

handle_info(become_master, State) ->
    [Node] =nodes(),
    sip_db:install(master),
    add_children(),
    {noreply, State#state{role=master, master_node=node(), slave_node = Node}};

handle_info(become_slave, State) ->
    case State#state.master_node =:= node() of
        false ->
            io:format("Become slave from zero/slave ~n"),
            [AnotherNode] = nodes(),
            {noreply, State#state{role=slave, master_node=AnotherNode, slave_node = node()}};
        true ->
            io:format("Become slave from master~n"),
            remove_children(),
            [AnotherNode] = nodes(),
            {noreply, State#state{role=slave, master_node=AnotherNode, slave_node = node()}}
    end;

handle_info({nodedown, Node}, State) ->
    io:format("Node:~p~n",[Node]),
    io:format("Current state ~p~n",[State#state.master_node]),
    case State#state.master_node =:= Node of
        true ->
            io:format("We are master now~n"),
            add_children(),
            {noreply,State#state{role=master, master_node=Node, slave_node = node()}};
        false ->
            {noreply, State}
    end;

handle_info({nodeup, Node}, State) ->
    io:format("Node:~p~n",[Node]),
    io:format("Current state ~p~n",[State#state.master_node]),
    sip_db:install(change),
    remove_children(),
    {noreply, State};

handle_info(_Info, State) ->
    {noreply, State}.


handle_call(stop, _From, State) ->
    {stop, normal, stopped, State};

handle_call(_Request, _From, State) ->
    {reply, ok, State}.

handle_cast(_Msg, State) ->
    {noreply, State}.

terminate(_Reason, _State) ->
    ok.

code_change(_OldVsn, State, _Extra) ->
    {ok, State}.


add_children() ->
    nksip:start_link(sip_server, #{
        sip_local_host => "localhost",
        plugins => [nksip_registrar],
        sip_listen => "sip:0.0.0.0:5060"
    }),
    nksip:start_link(client1, #{
        sip_local_host => "localhost",
        callback => sip_client,
        sip_from => "sip:client1@127.0.0.1",
        plugins => [nksip_uac_auto_auth],
        sip_listen => "sip:127.0.0.1:5075"
    }),

    ChildSpecs = [
        #{
            id => sip_client,
            start => {sip_client, start_link, []},
            restart => permanent,
            shutdown => 5000,
            type => worker,
            modules => [sip_client]
        },
        #{
            id => sip_alarm,
            start => {sip_alarm, start_link, []},
            restart => permanent,
            shutdown => 5000,
            type => worker,
            modules => [sip_alarm]
        }
    ],

    lists:foreach(
        fun(Spec) ->
            supervisor:start_child(sip_sup, Spec) end,
        ChildSpecs
    ).

remove_children() ->
    nksip:stop(client1),
    nksip:stop(sip_server),

    ChildSpecs = [sip_alarm, sip_client],
    lists:foreach(
        fun(SpecId) ->
            supervisor:terminate_child(sip_sup, SpecId),
            supervisor:delete_child(sip_sup, SpecId)
        end,
        ChildSpecs
    ).