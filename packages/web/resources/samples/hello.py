from dataclasses import dataclass


@dataclass
class Greeting:
    name: str
    times: int = 1

    def lines(self):
        """One line for each time."""
        return [f"Hello, {self.name}!" for _ in range(self.times)]


if __name__ == "__main__":
    print("\n".join(Greeting("puyvim", 3).lines()))
