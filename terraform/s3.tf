resource "aws_s3_bucket" "example" {
  bucket = "my-tf-test-bucket"

  tags = {
    Name        = "My Tf bucket"
    Environment = "Local"
  }
}

resource "aws_s3_object" "object" {
  key    = "my-object"
  bucket = aws_s3_bucket.example.bucket
}
