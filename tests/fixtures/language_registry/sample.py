import os
from math import sqrt

class Greeter:
    def hello(self, name):
        return f"hi {name}"

def helper(x):
    return sqrt(x)

def main():
    g = Greeter()
    helper(4)
    print(os.name)
