APP = sip
NODE = sip2
REBAR = rebar3
AFLAGS = '-kernel shell_history enabled -kernel logger_sasl_compatible true '

.PHONY: sip rel stagedevrel package version all tree shell

all: version compile

compile:
	$(REBAR) compile

first: compile
	ERL_AFLAGS=$(AFLAGS) $(REBAR) shell --name $(APP)@127.0.0.1 --config config/app.config --setcookie nk --apps sip

second: compile
	ERL_AFLAGS=$(AFLAGS) $(REBAR) shell --name $(NODE)@127.0.0.1 --config config/app.config --setcookie nk --apps sip
