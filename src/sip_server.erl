-module(sip_server).

-export([sip_get_user_pass/4, sip_authorize/3,sip_route/5,sip_register/2]).
-export([srv_init/2, srv_handle_call/3,sip_invite/2,add_to_json/5,delete_from_json/1]).

-include_lib("nkserver/include/nkserver_module.hrl").

sip_get_user_pass(User, _Realm, _Req, _Call) ->
    find_pass_userauth(User).

sip_authorize(AuthList, Req, _Call) ->
    Method = nksip_sipmsg:get_meta(method, Req),
    FromUser = nksip_sipmsg:get_meta(from_user, Req),
    FoundedUser = find_user_no_auth(FromUser),
    case lists:member(dialog, AuthList) orelse lists:member(register, AuthList) of
        true ->
            ok;
        false when Method =:= 'INVITE' ->
            ok;
        false when Method =:= 'REGISTER' andalso FoundedUser =/= [] ->
            ok;
        false ->
            case proplists:get_value({digest, <<"nksip">>}, AuthList) of
                true ->
                    ok;            % Password is valid
                false ->
                    forbidden;     % User has failed authentication
                invalid ->
                    ok;
                undefined ->
                    {proxy_authenticate, <<"nksip">>}
            end
    end.

sip_route(_Scheme, <<>>, <<"localhost">>, _Req, _Call) ->
    process;

sip_route(Scheme, User, <<"localhost">>, _Req, _Call) ->
    ParsedUser = string:tokens(binary_to_list(User), "*#"),
    case ParsedUser of
    [_TimerDigits,_TimerID, _Time] ->
        process;
    [_TimerDigits,_TimerID] ->
        process;
    [_User] ->
        UriList = nksip_registrar:find(?MODULE, Scheme, User, <<"localhost">>),
        {proxy, UriList, [record_route]}
      end;

sip_route(_Scheme, _User, _Domain, Req, _Call) ->
    case nksip_request:is_local_ruri(Req) of
        true ->
            process;
        false ->
            proxy
    end.


sip_register(Req, _Call) ->
    {ok, [{from_scheme, FromScheme}, {from_user, FromUser}, {from_domain, FromDomain}]} =
        nksip_request:get_metas([from_scheme, from_user, from_domain], Req),
    {ok, [{to_scheme, ToScheme}, {to_user, ToUser}, {to_domain, ToDomain}]} =
        nksip_request:get_metas([to_scheme, to_user, to_domain], Req),
    case {FromScheme, FromUser, FromDomain} of
        {ToScheme, ToUser, ToDomain} ->
            io:format("Got register msg: ~p~n", [{ToUser, ToDomain}]),
            {reply, nksip_registrar:request(Req)};
        _ ->
            {reply, forbidden}
    end.

sip_invite(Req, _Call) ->
    {ok, [{scheme, Scheme}, {from_user, FromUser}, {user, User},{domain, Domain}]} =
                            nksip_request:get_metas([scheme, from_user,user,domain], Req),
    case nksip_registrar:find(?MODULE, Scheme, FromUser, Domain) of
        [] ->
            {reply, forbidden};
        _UriList ->
            {ok, Body} = nksip_request:body(Req),
            case nksip_sdp:is_sdp(Body) of
                true ->
                    Contact = nksip_sipmsg:get_meta(contacts, Req),
                    case string:split(binary_to_list(User), "*", all) of
                        [_, "4802", TimerId, Time] when length(Time) > 0 ->
                            TimerDigits = "4802";
                        [_, "%234802", TimerId, Time] ->
                            TimerDigits = "*%234802";
                        ["%234802", TimerId, Time] ->
                            TimerDigits = "%234802";
                        ["%234802", TimerId] ->
                            TimerDigits = "%234802",
                            Time = 0;
                        [_, "%234802", TimerId] ->
                            TimerDigits = "*%234802",
                            Time = 0;
                        _ ->
                            TimerDigits = 0, TimerId = 0, Time = 0,
                            {reply, 503}
                    end,
                    io:format("~p~n", [TimerDigits]),
                    case TimerDigits of
                        "4802" ->
                            Sec = gen_server:call(sip_alarm, {start_alarm, Contact, User}),
                            io:format("~p~n", [Sec]),
                            case Sec of
                                {error, alarm_found} ->
                                    {reply, 403};
                                {error, invalid_time_alarm} ->
                                    {reply, 503};
                                Sec when is_number(Sec) ->
                                    {reply, {487, [{add, "retry-after", Sec}]}}
                            end;
                        "*%234802" ->
                            Request = gen_server:call(sip_alarm, {check_alarm, Contact, TimerId}),
                            io:format("~p~n", [Request]),
                            case Request of
                                {ok, alarm_found} ->
                                    {reply, 200};
                                {error, alarm_not_found} ->
                                        {reply, 404}
                            end;
                        "%234802" ->
                            Request = gen_server:call(sip_alarm, {delete_alarm, Contact, TimerId}),
                            io:format("~p~n", [Request]),
                            case Request of
                                {ok, delete} ->
                                    {reply, 200};
                                {error, alarm_not_found} ->
                                    {reply, 503}
                            end
                    end;
                false ->
                    {reply, forbidden}
            end
    end.

srv_init(_Service, State) ->
    nkserver:put(?MODULE, started, httpd_util:rfc1123_date()),
    {ok, State}.

srv_handle_call(get_started, _From, #{started:=Started}=State) ->
    {reply, {ok, Started}, State}.


get_users_from_json() ->
    {ok, Binary} = file:read_file("priv/users.json"),
    Output = jsx:decode(Binary),
    #{<<"users">> := Users} = Output,
    Users.

put_users_to_json(NewUsers) ->
    NewData = #{<<"users">> => NewUsers},
    io:format("NewUsers:~p~n",[NewData]),
    Encoded = jsx:encode(NewData),
    file:write_file("priv/users.json",Encoded).

find_user_no_auth(UserFrom)->
    Users = get_users_from_json(),
    Filter = fun(UserMap) ->
        Auth = maps:get(<<"userAuth">>, UserMap),
        UserPhone = maps:get(<<"userPhone">>, UserMap),
        AuthType = maps:get(<<"authType">>, Auth),
        AuthType == <<"no">> andalso  UserPhone == UserFrom
    end,
    UserList = lists:filter(Filter, Users),
    % io:format("After filter found user list ~p~n",[UserList]),
    UserList.


find_pass_userauth(User)->
    Users = get_users_from_json(),
    Filter = fun(UserMap) ->
        Auth = maps:get(<<"userAuth">>, UserMap),
        Login = maps:get(<<"userLogin">>, Auth),
        AuthType = maps:get(<<"authType">>, Auth),
        AuthType == <<"yes">> andalso  Login == User
    end,
    UserList = lists:filter(Filter, Users),
    io:format("After filter found user list ~p~n",[UserList]),
    case UserList of
        [] -> <<>>;
        _ ->
            [UserMap] = UserList,
            #{<<"userAuth">> := UserAuth} = UserMap,
            #{<<"userPass">> := UserPass} = UserAuth,
            UserPass
    end.

get_last_id() ->
    Users = get_users_from_json(),
    List = [maps:get(<<"userID">>, User) || User <- Users],
    Max = lists:max(List) ,
    binary_to_integer(Max).

found_phone(UserPhone) ->
    Users = get_users_from_json(),
    List = [binary_to_integer(maps:get(<<"userPhone">>, User)) || User <- Users],
    Filter = lists:filter(fun(X) -> X =:= list_to_integer(UserPhone) end,List),
    Filter.

add_to_json(UserName, UserPhone, AuthType, UserLogin, UserPass) ->
    LastID = integer_to_binary(get_last_id() + 1),
    Founded = found_phone(UserPhone),
    io:format("Found:~p~n",[Founded]),
    case Founded of
        [] ->
            AuthParams = #{<<"authType">> =>list_to_binary(AuthType),
            <<"userLogin">> => list_to_binary(UserLogin),
            <<"userPass">> => list_to_binary(UserPass)},

            NewUser =#{<<"userID">> => LastID,
            <<"userName">> => list_to_binary(UserName),
            <<"userPhone">> => list_to_binary(UserPhone),
            <<"userAuth">> => AuthParams},

            Users = get_users_from_json(),

            NewUsers =  Users ++ [NewUser],
            put_users_to_json(NewUsers);
        _ ->
            {error, number_is_already_defined}
        end.

delete_from_json(UserPhone) ->
    case found_phone(UserPhone) of
        [] -> {error, number_not_found};
        _ ->
            Users = get_users_from_json(),
            Filter = fun(UserMap) ->
                UserPhoneJSON = maps:get(<<"userPhone">>, UserMap),
                list_to_binary(UserPhone) == UserPhoneJSON
            end,
            UserToDelete= hd(lists:filter(Filter, Users)),
            NewUsers = lists:delete(UserToDelete,Users),
            put_users_to_json(NewUsers)
    end.


% sip_server:add_to_json("test", "3003", "yes", "3003", "1234").
% sip_server:delete_from_json("3003").
