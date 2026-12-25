// Command vectorgen prints the test vectors shared by the two apps.
package main

import (
	"os"

	"github.com/acascioli/porchlight/server/internal/wire"
)

func main() {
	if _, err := os.Stdout.Write(wire.VectorsJSON()); err != nil {
		os.Exit(1)
	}
}
