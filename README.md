# Alarm 

## 1. Building a container

docker build -t alarm .

## 2. Running a container
docker run
--network host
-e TZ=Asia/Novosibirsk
-it --rm \-p 5060:5060/udp
alarm

## 3. Running an application in a container
make first

## Master/Slave mode

Run a new container.

docker run --network host -e TZ=Asia/Novosibirsk-it --rm -p 5060:5060/udp alarm

Then run the same application with the make second command, after which it will automatically determine which instance will be the Master and which will be the Slave.

make second