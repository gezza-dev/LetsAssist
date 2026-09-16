// Run once on Windows to create disposable laboratory credentials for Squid.
package main

import (
 "crypto/rand"
 "encoding/base64"
 "fmt"
 "os"
 "path/filepath"
 "golang.org/x/crypto/bcrypt"
)

func main() {
 if err:=run();err!=nil {fmt.Fprintln(os.Stderr,err);os.Exit(1)}
}
func run() error {
 exe,err:=os.Executable();if err!=nil{return err}
 path:=filepath.Join(filepath.Dir(exe),"users")
 b:=make([]byte,18);if _,err=rand.Read(b);err!=nil{return err}
 password:=base64.RawURLEncoding.EncodeToString(b)
 hash,err:=bcrypt.GenerateFromPassword([]byte(password),12);if err!=nil{return err}
 f,err:=os.OpenFile(path,os.O_WRONLY|os.O_CREATE|os.O_EXCL,0600)
 if err!=nil{return fmt.Errorf("cannot create users file (an existing file is never overwritten): %w",err)}
 _,err=fmt.Fprintf(f,"letsassist-lab:%s\n",hash);closeErr:=f.Close();if err!=nil{return err};if closeErr!=nil{return closeErr}
 fmt.Println("Created users with a bcrypt hash. Copy users to the NAS beside compose.yaml.")
 fmt.Println("Username: letsassist-lab")
 fmt.Println("Password:",password)
 fmt.Println("Save this disposable password now; it is not stored in plaintext.")
 return nil
}
