package sample

import "fmt"

type Box struct {
	Value int
}

func Hello(name string) string {
	return fmt.Sprintf("hi %s", name)
}

func Run() {
	Hello("world")
}
