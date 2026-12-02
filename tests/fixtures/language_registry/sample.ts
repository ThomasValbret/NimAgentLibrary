import { readFile } from "fs";

export function greet(name: string): string {
  return "hi " + name;
}

export class Box {
  value = 1;
}

export const answer = 42;

export function run(): void {
  greet("world");
}
