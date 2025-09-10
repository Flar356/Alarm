FROM erlang:21

WORKDIR /app

COPY rebar.config* ./

RUN rebar3 deps

COPY . .

RUN rebar3 compile

CMD ["/bin/bash"]